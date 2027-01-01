package dev.bergercookie.tefteri

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.widget.Toast
import org.json.JSONObject

/**
 * Shows the reminders of the server as notifications.
 *
 * The server says what to remind and when (`GET /reminders`). This class sets one alarm for each
 * reminder, and shows the notification when the alarm goes off, unless the server has dropped the
 * reminder by then (the task is done, the review is done). It asks the server again every half
 * hour, when the app opens, and after a restart of the phone.
 */
object ReminderScheduler {
    const val ACTION_SYNC = "dev.bergercookie.tefteri.reminders.SYNC"
    const val ACTION_SHOW = "dev.bergercookie.tefteri.reminders.SHOW"
    const val ACTION_TASK = "dev.bergercookie.tefteri.reminders.TASK"

    /** The channel of the tasks that are due. */
    const val CHANNEL_TASKS = "task-reminders"

    /** The channel of the calendar events. */
    const val CHANNEL_EVENTS = "event-reminders"

    /** The channel of the weekly, monthly and annual reviews (the first channel, so it keeps its name). */
    const val CHANNEL_REVIEWS = "reminders"

    /** The tag of the notification that heads a stack. A reminder has no tag, so the ids never clash. */
    const val SUMMARY_TAG = "summary"

    private const val PREFS = "tefteri_reminders"
    private const val SCHEDULED = "scheduled"
    private const val FIRED = "fired"
    private const val LOOK_BACK_MINUTES = 10L
    private const val HOURS_AHEAD = 48
    private const val KEEP_FIRED_MILLIS = 3L * 24 * 60 * 60 * 1000
    private const val HALF_HOUR = 30L * 60 * 1000

    private val lock = Any()

    private fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun read(context: Context, key: String): JSONObject =
        try {
            JSONObject(prefs(context).getString(key, "{}") ?: "{}")
        } catch (e: Exception) {
            JSONObject()
        }

    private fun write(context: Context, key: String, value: JSONObject) {
        prefs(context).edit().putString(key, value.toString()).apply()
    }

    /** Asks the server what to remind and sets the alarms. Blocks while it asks. */
    fun sync(context: Context, now: Long = System.currentTimeMillis()) {
        synchronized(lock) {
            when (val result = ReminderData.fetch(context, now - LOOK_BACK_MINUTES * 60_000, HOURS_AHEAD)) {
                is ReminderResult.NotSignedIn -> cancelAll(context)
                is ReminderResult.Failed -> Unit // keep the alarms that are set
                is ReminderResult.Loaded -> apply(context, result.items, now)
            }
            schedulePeriodic(context)
        }
    }

    private fun apply(context: Context, items: List<ReminderItem>, now: Long) {
        val alarms = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val scheduled = read(context, SCHEDULED)
        val fired = read(context, FIRED)
        val wanted = items.filter { !fired.has(it.id) }.associateBy { it.id }
        // Drop the alarms of reminders that the server does not list any more.
        val stale = scheduled.keys().asSequence().filter { it !in wanted }.toList()
        for (id in stale) {
            cancel(context, alarms, id)
            scheduled.remove(id)
        }
        for ((id, item) in wanted) {
            // The link is part of what was set: an alarm with an older link is set again.
            if (scheduled.optString(id) == "${item.fireAt}|${item.link}|${item.at}|${item.detail}|${item.taskId}") continue
            // A reminder whose time has just passed (a task that was added late) fires at once.
            set(context, alarms, item, maxOf(item.fireAt, now + 1_000))
            scheduled.put(id, "${item.fireAt}|${item.link}|${item.at}|${item.detail}|${item.taskId}")
        }
        val keep = JSONObject()
        for (id in fired.keys()) {
            if (now - fired.optLong(id) < KEEP_FIRED_MILLIS) keep.put(id, fired.optLong(id))
        }
        write(context, SCHEDULED, scheduled)
        write(context, FIRED, keep)
    }

    private fun cancelAll(context: Context) {
        val alarms = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val scheduled = read(context, SCHEDULED)
        for (id in scheduled.keys().asSequence().toList()) cancel(context, alarms, id)
        write(context, SCHEDULED, JSONObject())
    }

    private fun showIntent(context: Context, id: String): Intent =
        Intent(context, ReminderReceiver::class.java)
            .setAction(ACTION_SHOW)
            // The data makes the intent of each reminder different, so that each has its own alarm.
            .setData(Uri.parse("tefteri-reminder:${Integer.toHexString(id.hashCode())}"))

    private fun set(context: Context, alarms: AlarmManager, item: ReminderItem, at: Long) {
        val intent = putItem(showIntent(context, item.id), item)
        val pending = PendingIntent.getBroadcast(
            context,
            item.id.hashCode(),
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val exact = Build.VERSION.SDK_INT < Build.VERSION_CODES.S || alarms.canScheduleExactAlarms()
        if (exact) {
            alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pending)
        } else {
            // Without the permission for exact alarms, the phone may delay the alarm a little.
            alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pending)
        }
    }

    private fun cancel(context: Context, alarms: AlarmManager, id: String) {
        val pending = PendingIntent.getBroadcast(
            context,
            id.hashCode(),
            showIntent(context, id),
            PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE,
        ) ?: return
        alarms.cancel(pending)
        pending.cancel()
    }

    /** Asks the server again every half hour, also when the app is closed. */
    fun schedulePeriodic(context: Context) {
        val alarms = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val pending = PendingIntent.getBroadcast(
            context,
            0,
            Intent(context, ReminderReceiver::class.java).setAction(ACTION_SYNC),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        alarms.setInexactRepeating(
            AlarmManager.RTC,
            System.currentTimeMillis() + HALF_HOUR,
            HALF_HOUR,
            pending,
        )
    }

    /**
     * The alarm of [item] went off. The notification is shown unless the server has dropped the
     * reminder since (the task is done, the review is done). With no answer from the server, it is
     * shown, because a late reminder is better than none.
     */
    fun fire(context: Context, item: ReminderItem, now: Long = System.currentTimeMillis()) {
        synchronized(lock) {
            if (read(context, FIRED).has(item.id)) return
            val still = ReminderData.fetch(context, item.fireAt - 2 * 60_000, 1)
            val dropped = when (still) {
                is ReminderResult.Loaded -> still.items.none { it.id == item.id }
                is ReminderResult.NotSignedIn -> true
                is ReminderResult.Failed -> false
            }
            val scheduled = read(context, SCHEDULED)
            scheduled.remove(item.id)
            write(context, SCHEDULED, scheduled)
            if (dropped) return
            show(context, item)
            val fired = read(context, FIRED)
            fired.put(item.id, now)
            write(context, FIRED, fired)
        }
    }

    /** The intent of a button of a task notification: the receiver does the work off the main thread. */
    private fun taskPending(context: Context, item: ReminderItem, op: TaskOp): PendingIntent {
        val intent = putItem(
            Intent(context, ReminderReceiver::class.java)
                .setAction(ACTION_TASK)
                // The reminder and the button are in the address, so that each button of each
                // notification has an intent of its own.
                .setData(Uri.parse("tefteri-reminder-task:${Integer.toHexString(item.id.hashCode())}/${op.key}")),
            item,
        ).putExtra("op", op.key)
        return PendingIntent.getBroadcast(
            context,
            (item.id + op.key).hashCode(),
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    /** Puts what the notification of [item] needs into an intent. [itemOf] reads it back. */
    fun putItem(intent: Intent, item: ReminderItem): Intent =
        intent
            .putExtra("id", item.id)
            .putExtra("kind", item.kind)
            .putExtra("title", item.title)
            .putExtra("body", item.body)
            .putExtra("fireAt", item.fireAt)
            .putExtra("link", item.link)
            .putExtra("at", item.at ?: -1L)
            .putExtra("verb", item.verb)
            .putExtra("detail", item.detail)
            .putExtra("taskId", item.taskId)

    /** The reminder that an intent of [putItem] holds, or null when it holds none. */
    fun itemOf(intent: Intent): ReminderItem? {
        val id = intent.getStringExtra("id") ?: return null
        return ReminderItem(
            id = id,
            kind = intent.getStringExtra("kind") ?: "",
            title = intent.getStringExtra("title") ?: "",
            body = intent.getStringExtra("body") ?: "",
            fireAt = intent.getLongExtra("fireAt", System.currentTimeMillis()),
            link = intent.getStringExtra("link") ?: "/",
            at = intent.getLongExtra("at", -1L).takeIf { it >= 0 },
            verb = intent.getStringExtra("verb"),
            detail = intent.getStringExtra("detail"),
            taskId = intent.getStringExtra("taskId"),
        )
    }

    /**
     * A button of the notification of a task was pressed. When the server did it, the notification
     * goes away, a short message says what was done, and the alarms are set again (a task that
     * moved to tomorrow has a reminder tomorrow). When it did not, the notification stays with a
     * line that says why, so that the person can try again.
     */
    fun runTaskAction(context: Context, item: ReminderItem, op: TaskOp) {
        val taskId = item.taskId ?: return
        when (TaskActions.run(context, taskId, op)) {
            TaskOutcome.Done -> {
                val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                manager.cancel(item.id.hashCode())
                removeEmptySummary(manager, channelOf(item), item.id.hashCode())
                toast(context, context.getString(op.doneText))
                sync(context)
            }
            TaskOutcome.SignIn -> show(context, item, context.getString(R.string.reminder_failed_sign_in))
            TaskOutcome.NoDueDate -> show(context, item, context.getString(R.string.reminder_failed_no_due_date))
            TaskOutcome.Failed -> show(context, item, context.getString(R.string.reminder_failed_server))
        }
    }

    private fun toast(context: Context, text: String) {
        Handler(Looper.getMainLooper()).post { Toast.makeText(context, text, Toast.LENGTH_SHORT).show() }
    }

    /** The channel of [item]: tasks, calendar events, or the reviews. */
    fun channelOf(item: ReminderItem): String =
        when (item.kind) {
            "task" -> CHANNEL_TASKS
            "event" -> CHANNEL_EVENTS
            else -> CHANNEL_REVIEWS
        }

    /** A calendar for the events, and the mark of the app for the rest. */
    private fun iconOf(channel: String): Int =
        if (channel == CHANNEL_EVENTS) R.drawable.ic_stat_event else R.drawable.ic_stat_reminder

    /** Shows the notification of [item]. [note] is a line under the text, for a button that failed. */
    fun show(context: Context, item: ReminderItem, note: String? = null) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channel = channelOf(item)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            for ((id, name, description) in listOf(
                Triple(CHANNEL_TASKS, R.string.reminders_channel_tasks, R.string.reminders_channel_tasks_description),
                Triple(CHANNEL_EVENTS, R.string.reminders_channel_events, R.string.reminders_channel_events_description),
                Triple(CHANNEL_REVIEWS, R.string.reminders_channel_reviews, R.string.reminders_channel_reviews_description),
            )) {
                manager.createNotificationChannel(
                    NotificationChannel(id, context.getString(name), NotificationManager.IMPORTANCE_HIGH)
                        .apply { this.description = context.getString(description) },
                )
            }
        }
        val open = Intent(Intent.ACTION_VIEW, Uri.parse("tefteri://app${item.link}"))
            .setClass(context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val tap = PendingIntent.getActivity(
            context,
            item.id.hashCode(),
            open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, channel)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context).setPriority(Notification.PRIORITY_HIGH)
        }
        // A task has buttons: done, no due date, tomorrow. Android shows three at most.
        if (item.kind == "task" && !item.taskId.isNullOrEmpty()) {
            for ((op, label) in listOf(
                TaskOp.COMPLETE to R.string.reminder_action_complete,
                TaskOp.NO_DATE to R.string.reminder_action_no_date,
                TaskOp.TOMORROW to R.string.reminder_action_tomorrow,
            )) {
                @Suppress("DEPRECATION")
                builder.addAction(0, context.getString(label), taskPending(context, item, op))
            }
        }
        val text = listOfNotNull(item.text(), note).joinToString("\n")
        val notification = builder
            .setSmallIcon(iconOf(channel))
            .setContentTitle(item.title)
            .setContentText(note ?: item.text())
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setContentIntent(tap)
            .setAutoCancel(true)
            .setCategory(Notification.CATEGORY_REMINDER)
            // Tasks and events pile up in separate stacks, each under the summary of [showSummary].
            .setGroup(channel)
            .setWhen(item.fireAt)
            .build()
        // The same id replaces a notification that is there, so a reminder never shows twice.
        manager.notify(item.id.hashCode(), notification)
        showSummary(context, manager, channel, item.fireAt)
    }

    /**
     * Posts the notification that heads the stack of [channel]. Without it, Android does not make
     * a stack of its own for a group, and piles all the notifications of the app together. Android
     * shows it only as the header of the stack, and it makes no sound.
     */
    private fun showSummary(context: Context, manager: NotificationManager, channel: String, at: Long) {
        val title = context.getString(
            when (channel) {
                CHANNEL_TASKS -> R.string.reminders_channel_tasks
                CHANNEL_EVENTS -> R.string.reminders_channel_events
                else -> R.string.reminders_channel_reviews
            },
        )
        val open = Intent(context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val tap = PendingIntent.getActivity(
            context,
            channel.hashCode(),
            open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, channel).setGroupAlertBehavior(Notification.GROUP_ALERT_CHILDREN)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }
        val summary = builder
            .setSmallIcon(iconOf(channel))
            .setContentTitle(title)
            .setSubText(title)
            .setContentIntent(tap)
            .setAutoCancel(true)
            .setCategory(Notification.CATEGORY_REMINDER)
            .setGroup(channel)
            .setGroupSummary(true)
            .setWhen(at)
            .build()
        manager.notify(SUMMARY_TAG, channel.hashCode(), summary)
    }

    /**
     * Takes the header of the stack of [channel] away when no reminder is left under it. Android
     * does this by itself when the person swipes the last one away, but not when the app does.
     * [gone] is the reminder that was just cancelled, which may still be listed.
     */
    private fun removeEmptySummary(manager: NotificationManager, channel: String, gone: Int) {
        val left = manager.activeNotifications.any {
            it.notification.group == channel && it.tag != SUMMARY_TAG && it.id != gone
        }
        if (!left) manager.cancel(SUMMARY_TAG, channel.hashCode())
    }
}
