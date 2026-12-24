package dev.bergercookie.tefteri

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.Uri
import android.view.View
import android.widget.RemoteViews
import androidx.core.widget.RemoteViewsCompat
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale

/** Everything that one agenda widget shows. */
data class AgendaScreen(
    val dayKey: String,
    /** The text between the arrows. */
    val date: String,
    val tasks: Boolean,
    val rows: List<AgendaItem> = emptyList(),
    /** Shown in place of the list: loading, nothing planned, sign in. */
    val message: String? = null,
    /** A line above the list: the list is old because the server could not be reached. */
    val note: String? = null,
    /** The button above the list that shows or hides the events that are over. */
    val earlier: String? = null,
)

/**
 * Draws the agenda widgets.
 *
 * A widget is always drawn whole: header and list go to the launcher in one update, made from what
 * is on the phone ([AgendaState], [AgendaData]) and from nothing else. So a tap shows its result at
 * once, the date can never disagree with the list, and there is nothing to send again later.
 */
object AgendaRender {
    const val PAST_ALPHA = 0.45f
    private const val MAX_ROWS = 100

    private val lock = Any()

    fun screen(context: Context, id: Int): AgendaScreen {
        val day = AgendaState.shownDay(context, id)
        val key = AgendaData.dayKey(day)
        val offset = AgendaState.offset(context, id)
        val tasks = AgendaState.view(context, id) == AgendaState.VIEW_TASKS
        val base = AgendaScreen(key, dateLabel(context, offset, day), tasks)
        fun text(res: Int) = context.getString(res)

        if (!AgendaData.signedIn(context)) return base.copy(message = text(R.string.agenda_sign_in))
        val kept = AgendaData.keptRows(context, key, AgendaState.clock())
            ?: return base.copy(
                message = text(
                    when {
                        !online(context) -> R.string.agenda_no_network
                        AgendaData.failed(context, key) -> R.string.agenda_failed
                        else -> R.string.agenda_loading
                    },
                ),
            )
        val note = if (!AgendaData.failed(context, key)) null else context.getString(
            R.string.agenda_stale, staleLabel(AgendaData.kept(context, key)?.at ?: 0L, AgendaState.clock()),
        )
        val all = kept.items.filter { it.isTask == tasks }
        var rows = all
        var earlier: String? = null
        // On today, the events that are over are put away, so that the next one is at the top.
        val over = if (!tasks && offset == 0) all.count { it.past } else 0
        if (over > 0) {
            val shows = AgendaState.showsEarlier(context, id)
            if (!shows) rows = all.filterNot { it.past }
            earlier = if (shows) text(R.string.agenda_hide_earlier)
            else context.resources.getQuantityString(R.plurals.agenda_show_earlier, over, over)
        }
        val message = when {
            rows.isNotEmpty() -> null
            all.isNotEmpty() -> text(R.string.agenda_no_more_events)
            else -> text(if (tasks) R.string.agenda_empty_tasks else R.string.agenda_empty_events)
        }
        return base.copy(rows = rows.take(MAX_ROWS), message = message, note = note, earlier = earlier)
    }

    private fun online(context: Context): Boolean =
        context.getSystemService(ConnectivityManager::class.java).activeNetwork != null

    fun drawAll(context: Context) {
        for (id in AgendaState.ids(context)) draw(context, id)
        scheduleTick(context)
    }

    /** Draws widget [id]. [toTop] puts the list back at its start: for another day or view. */
    fun draw(context: Context, id: Int, toTop: Boolean = false) {
        if (id == AppWidgetManager.INVALID_APPWIDGET_ID) return
        // One at a time, so that a draw that read an older day cannot arrive after a newer one.
        synchronized(lock) {
            val views = views(context, id, screen(context, id))
            if (toTop) views.setScrollPosition(R.id.agenda_list, 0)
            AppWidgetManager.getInstance(context).updateAppWidget(id, views)
        }
    }

    fun views(context: Context, id: Int, screen: AgendaScreen): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.tefteri_agenda_widget)
        views.setTextViewText(R.id.agenda_date, screen.date)
        for ((tab, on) in listOf(R.id.agenda_tab_events to !screen.tasks, R.id.agenda_tab_tasks to screen.tasks)) {
            views.setInt(tab, "setBackgroundResource", if (on) R.drawable.widget_tab_selected else R.drawable.widget_button_background)
            views.setTextColor(tab, context.getColor(if (on) R.color.widget_ink else R.color.widget_muted))
        }
        for ((view, action) in listOf(
            R.id.agenda_previous to AgendaWidgetProvider.ACTION_PREVIOUS,
            R.id.agenda_next to AgendaWidgetProvider.ACTION_NEXT,
            // The date goes back to today, and so does the calendar button, which is easier to find.
            R.id.agenda_date to AgendaWidgetProvider.ACTION_TODAY,
            R.id.agenda_today to AgendaWidgetProvider.ACTION_TODAY,
            R.id.agenda_refresh to AgendaWidgetProvider.ACTION_REFRESH,
            R.id.agenda_tab_events to AgendaWidgetProvider.ACTION_EVENTS,
            R.id.agenda_tab_tasks to AgendaWidgetProvider.ACTION_TASKS,
            R.id.agenda_earlier to AgendaWidgetProvider.ACTION_EARLIER,
        )) {
            views.setOnClickPendingIntent(view, broadcast(context, id, action))
        }
        val day = "tefteri://app/?date=${screen.dayKey}"
        // The plus opens the app on the menu with a note, a task and an event, for the shown day.
        views.setOnClickPendingIntent(R.id.agenda_add, open(context, id, Uri.parse("$day&add=menu")))

        fun line(view: Int, text: String?) {
            views.setViewVisibility(view, if (text == null) View.GONE else View.VISIBLE)
            views.setTextViewText(view, text ?: "")
        }
        line(R.id.agenda_note, screen.note)
        line(R.id.agenda_earlier, screen.earlier)
        line(R.id.agenda_message, screen.message)
        views.setOnClickPendingIntent(R.id.agenda_message, open(context, id, Uri.parse(day)))

        views.setViewVisibility(R.id.agenda_list, if (screen.rows.isEmpty()) View.GONE else View.VISIBLE)
        // A tap on a row opens the app at the item: the row adds its link to this intent.
        views.setPendingIntentTemplate(
            R.id.agenda_list,
            PendingIntent.getActivity(
                context, id, appIntent(context),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE,
            ),
        )
        val items = RemoteViewsCompat.RemoteCollectionItems.Builder()
            .setHasStableIds(false)
            .setViewTypeCount(1)
        screen.rows.forEachIndexed { i, item -> items.addItem(i.toLong(), row(context, screen.dayKey, item)) }
        RemoteViewsCompat.setRemoteAdapter(context, views, id, R.id.agenda_list, items.build())
        return views
    }

    /** One event or task. Every property is set, because the list uses its row views again. */
    fun row(context: Context, dayKey: String, item: AgendaItem): RemoteViews {
        val row = RemoteViews(context.packageName, R.layout.tefteri_agenda_row)
        row.setOnClickFillInIntent(R.id.agenda_row, Intent().setData(rowLink(dayKey, item)))
        val accent = context.getColor(R.color.widget_accent)
        row.setInt(R.id.agenda_swatch, "setBackgroundColor", if (item.color != 0) item.color else accent)
        val prefix = when {
            item.isTask && item.done -> "✓ "
            item.isTask -> "☐ "
            else -> ""
        }
        row.setTextViewText(R.id.agenda_title, prefix + item.title)
        row.setTextColor(
            R.id.agenda_title,
            context.getColor(if (item.done) R.color.widget_muted else R.color.widget_ink),
        )
        val time = if (item.time.isEmpty() && item.isTask) context.getString(R.string.agenda_task) else item.time
        val line = listOf(time, item.detail).filter { it.isNotEmpty() }.joinToString(" \u00b7 ")
        row.setViewVisibility(R.id.agenda_time, if (line.isEmpty()) View.GONE else View.VISIBLE)
        row.setTextViewText(R.id.agenda_time, line)
        row.setFloat(R.id.agenda_row, "setAlpha", if (item.past) PAST_ALPHA else 1f)
        return row
    }

    /**
     * Where a tap on a row goes: the planner at the day, with the task or the event opened. A row
     * that has no id (an old answer) opens the day only.
     */
    fun rowLink(dayKey: String, item: AgendaItem): Uri {
        val base = "tefteri://app/?date=$dayKey"
        if (item.id.isEmpty()) return Uri.parse(base)
        return Uri.parse("$base&${if (item.isTask) "task" else "event"}=${Uri.encode(item.id)}")
    }

    private fun appIntent(context: Context): Intent =
        Intent(Intent.ACTION_VIEW)
            .setClass(context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)

    private fun open(context: Context, id: Int, link: Uri): PendingIntent =
        PendingIntent.getActivity(
            context, id, appIntent(context).setData(link),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

    fun broadcast(context: Context, id: Int, action: String): PendingIntent {
        // The widget and the button are in the address of the intent, so every button of every
        // widget has an intent of its own. FOREGROUND: a tap must not wait in the queue of the
        // background broadcasts, where it can stay for many seconds.
        val intent = Intent(context, AgendaWidgetProvider::class.java)
            .setAction(action)
            .setData(Uri.parse("tefteri-agenda://widget/$id/${action.substringAfterLast('.').lowercase()}"))
            .putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
            .addFlags(Intent.FLAG_RECEIVER_FOREGROUND)
        return PendingIntent.getBroadcast(
            context, 0, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    /**
     * The next moment when the widgets look different with no new data: an event of today ends,
     * or the day changes.
     */
    fun nextChange(context: Context): Long {
        val now = AgendaState.clock()
        val midnight = AgendaState.today().apply {
            add(Calendar.DAY_OF_YEAR, 1)
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 5)
        }.timeInMillis
        val ends = AgendaData.keptRows(context, AgendaData.dayKey(AgendaState.today()), now)
            ?.items?.mapNotNull { it.endsAt }?.filter { it > now }
        return minOf(ends?.minOrNull() ?: midnight, midnight)
    }

    /** Sets an alarm for [nextChange]. It does not wake the phone: a dark screen needs no draw. */
    private fun scheduleTick(context: Context) {
        if (AgendaState.ids(context).isEmpty()) return
        context.getSystemService(AlarmManager::class.java)
            .set(AlarmManager.RTC, nextChange(context), tick(context))
    }

    fun cancelTick(context: Context) {
        context.getSystemService(AlarmManager::class.java).cancel(tick(context))
    }

    private fun tick(context: Context): PendingIntent =
        broadcast(context, AppWidgetManager.INVALID_APPWIDGET_ID, AgendaWidgetProvider.ACTION_TICK)

    /** "14:05" for a time of today, and "21 Nov 14:05" for an earlier day. */
    fun staleLabel(since: Long, now: Long = System.currentTimeMillis()): String {
        val then = Calendar.getInstance().apply { timeInMillis = since }
        val today = Calendar.getInstance().apply { timeInMillis = now }
        val sameDay = AgendaData.dayKey(then) == AgendaData.dayKey(today)
        return SimpleDateFormat(if (sameDay) "HH:mm" else "d MMM HH:mm", Locale.getDefault()).format(then.time)
    }

    /**
     * Two lines: "Today", "Tomorrow", "Yesterday" or the name of the weekday, and under it the
     * date, for example "Today" and "22 Nov".
     */
    fun dateLabel(context: Context, offset: Int, day: Calendar): String {
        val date = SimpleDateFormat("d MMM", Locale.getDefault()).format(day.time)
        val name = when (offset) {
            0 -> context.getString(R.string.agenda_today)
            1 -> context.getString(R.string.agenda_tomorrow)
            -1 -> context.getString(R.string.agenda_yesterday)
            else -> SimpleDateFormat("EEEE", Locale.getDefault()).format(day.time)
        }
        return "$name\n$date"
    }
}
