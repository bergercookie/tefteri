package dev.bergercookie.tefteri

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import androidx.test.core.app.ApplicationProvider
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.net.InetAddress
import java.net.ServerSocket

/** Runs the reminders on the JVM: the alarms, the notifications and the questions to the server. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class ReminderTest {
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val alarms get() = shadowOf(context.getSystemService(Context.ALARM_SERVICE) as AlarmManager)
    private val notifications get() =
        shadowOf(context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
    /** The reminders on the screen, without the headers of their stacks. */
    private val shownReminders get() = notifications.allNotifications.filter { !isSummary(it) }
    private val summaries get() = notifications.allNotifications.filter { isSummary(it) }
    private var server: ServerSocket? = null
    private val paths = mutableListOf<String>()
    private var status = 200

    /** Every call as `METHOD path`, in order. */
    private val calls = mutableListOf<String>()

    /** The answer to a call on a task (a button of a notification), and its body. */
    private var actionStatus = 200
    private var actionBody = "{}"
    private var reminders = listOf<ReminderItem>()
    private val now = 1_900_000_000_000L

    private fun item(id: String, minutes: Long, title: String = "Call Sam") = ReminderItem(
        id, "task", title, "Due at 14:30", now + minutes * 60_000, "/?date=2030-03-10",
    )

    private fun json(items: List<ReminderItem>): String =
        items.joinToString(",", "{\"reminders\":[", "]}") {
            """{"id":"${it.id}","kind":"${it.kind}","title":"${it.title}","body":"${it.body}",""" +
                """"fire_at":"${ReminderData.iso(it.fireAt)}","link":"${it.link}"}"""
        }

    @Before
    fun setUp() {
        val http = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
        server = http
        Thread {
            while (!http.isClosed) {
                try {
                    http.accept().use { socket ->
                        val input = socket.getInputStream().bufferedReader()
                        val requestLine = input.readLine().split(" ")
                        val path = requestLine[1]
                        synchronized(calls) { calls.add("${requestLine[0]} $path") }
                        var auth: String? = null
                        while (true) {
                            val line = input.readLine()
                            if (line.isNullOrEmpty()) break
                            if (line.startsWith("Authorization:", ignoreCase = true)) auth = line.substringAfter(":").trim()
                        }
                        synchronized(paths) { paths.add("$path|$auth") }
                        val onTask = path.startsWith("/api/v1/tasks/")
                        val code = if (onTask) actionStatus else status
                        val bytes = (if (onTask) actionBody else json(reminders)).toByteArray()
                        val out = socket.getOutputStream()
                        val head = if (code == 200) {
                            "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: ${bytes.size}\r\nConnection: close\r\n\r\n"
                        } else {
                            "HTTP/1.1 $code Error\r\nContent-Length: ${bytes.size}\r\nConnection: close\r\n\r\n"
                        }
                        out.write(head.toByteArray())
                        out.write(bytes)
                        out.flush()
                    }
                } catch (e: Exception) {
                    // The test closed the socket.
                }
            }
        }.apply { isDaemon = true }.start()
        signIn("token-1", "http://127.0.0.1:${http.localPort}")
    }

    @After
    fun tearDown() {
        server?.close()
    }

    private fun signIn(token: String?, address: String?) {
        context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE).edit().apply {
            if (token == null) remove("flutter.session_token") else putString("flutter.session_token", token)
            if (address == null) remove("flutter.server_address") else putString("flutter.server_address", address)
        }.commit()
    }

    private fun exactAlarms() = alarms.scheduledAlarms.filter { it.interval == 0L }

    @Test
    fun `the answer of the server becomes reminders`() {
        val parsed = ReminderData.parse(json(listOf(item("task:1", 15)))) as ReminderResult.Loaded
        assertEquals(listOf(item("task:1", 15)), parsed.items)
        assertEquals(ReminderResult.Failed, ReminderData.parse("not json"))
        assertEquals(now, ReminderData.millis(ReminderData.iso(now)))
    }

    @Test
    fun `a sync asks the server with the saved login and sets an alarm at each fire time`() {
        reminders = listOf(item("task:1", 15), item("event:2", 45, "Standup"))
        ReminderScheduler.sync(context, now)
        val request = paths.single()
        assertTrue(request, request.startsWith("/api/v1/reminders?from=") && request.contains("&hours=48"))
        assertTrue(request, request.endsWith("|Bearer token-1"))
        assertEquals(
            listOf(now + 15 * 60_000, now + 45 * 60_000),
            exactAlarms().map { it.triggerAtTime }.sorted(),
        )
    }

    @Test
    fun `a second sync does not set an alarm twice and drops the alarm of a reminder that is gone`() {
        reminders = listOf(item("task:1", 15), item("event:2", 45))
        ReminderScheduler.sync(context, now)
        ReminderScheduler.sync(context, now)
        assertEquals(2, exactAlarms().size)
        reminders = listOf(item("event:2", 45))  // the task was done in the meantime
        ReminderScheduler.sync(context, now)
        assertEquals(listOf(now + 45 * 60_000), exactAlarms().map { it.triggerAtTime })
    }

    @Test
    fun `a changed fire time moves the alarm`() {
        reminders = listOf(item("task:1", 15))
        ReminderScheduler.sync(context, now)
        reminders = listOf(item("task:1", 30))  // the user chose 30 minutes
        ReminderScheduler.sync(context, now)
        assertEquals(listOf(now + 30 * 60_000), exactAlarms().map { it.triggerAtTime })
    }

    @Test
    fun `a reminder whose time has just passed fires at once`() {
        reminders = listOf(item("task:late", -5))
        ReminderScheduler.sync(context, now)
        assertEquals(listOf(now + 1_000), exactAlarms().map { it.triggerAtTime })
    }

    @Test
    fun `a sync also sets the check every half hour`() {
        ReminderScheduler.sync(context, now)
        assertTrue(alarms.scheduledAlarms.any { it.interval == 30L * 60 * 1000 })
    }

    @Test
    fun `the notification shows when the server still lists the reminder, and only once`() {
        val task = item("task:1", 0)
        reminders = listOf(task)
        ReminderScheduler.sync(context, now)
        ReminderScheduler.fire(context, task, now)
        val shown = shownReminders.single()
        assertEquals("Call Sam", shown.extras.getString(Notification.EXTRA_TITLE))
        assertEquals("Due at 14:30", shown.extras.getString(Notification.EXTRA_TEXT))
        ReminderScheduler.fire(context, task, now)  // a second alarm for the same reminder
        assertEquals(1, shownReminders.size)
        // A sync that lists it again does not set its alarm again. (The alarm that went off is
        // still in the shadow of the alarm manager, because this test calls fire itself.)
        val before = exactAlarms().size
        ReminderScheduler.sync(context, now)
        assertEquals(before, exactAlarms().size)
    }

    @Test
    fun `no notification shows when the server dropped the reminder`() {
        val task = item("task:1", 0)
        reminders = listOf(task)
        ReminderScheduler.sync(context, now)
        reminders = emptyList()  // the task is done, or the review is done
        ReminderScheduler.fire(context, task, now)
        assertTrue(notifications.allNotifications.isEmpty())
    }

    @Test
    fun `a reminder shows when the server cannot be reached`() {
        val task = item("task:1", 0)
        status = 500
        ReminderScheduler.fire(context, task, now)
        assertEquals(1, shownReminders.size)
    }

    @Test
    fun `a failed sync keeps the alarms and a sign out removes them`() {
        reminders = listOf(item("task:1", 15))
        ReminderScheduler.sync(context, now)
        status = 500
        ReminderScheduler.sync(context, now)
        assertEquals(1, exactAlarms().size)
        signIn(null, null)
        ReminderScheduler.sync(context, now)
        assertTrue(exactAlarms().isEmpty())
    }

    @Test
    fun `tapping the notification opens the link in the app`() {
        val review = ReminderItem(
            "weekly_review:2030-03-04", "weekly_review", "Time for your weekly review",
            "Look back", now, "/week/plan?date=2030-03-11",
        )
        reminders = listOf(review)
        ReminderScheduler.fire(context, review, now)
        val tap = shownReminders.single().contentIntent
        val intent = shadowOf(tap).savedIntent
        assertEquals("tefteri://app/week/plan?date=2030-03-11", intent.data.toString())
        assertNull(intent.type)
    }

    @Test
    fun theTextShowsTheTimeInTheTimeZoneOfThePhone() {
        // 12:30 UTC is 14:30 in Athens (UTC+2 in winter) and 07:30 in New York (UTC-5).
        val at = ReminderData.millis("2030-01-10T12:30:00Z")
        val task = ReminderItem("t", "task", "Call Sam", "Due at 12:30", at, "/", at, "Due", "Home")
        assertEquals("Due at 14:30 \u00b7 Home", task.text(java.util.TimeZone.getTimeZone("Europe/Athens")))
        assertEquals("Due at 07:30 \u00b7 Home", task.text(java.util.TimeZone.getTimeZone("America/New_York")))
        val event = ReminderItem("e", "event", "Standup", "x", at, "/", at, "Starts", null)
        assertEquals("Starts at 14:30", event.text(java.util.TimeZone.getTimeZone("Europe/Athens")))
    }

    @Test
    fun aReviewKeepsTheTextOfTheServer() {
        val review = ReminderItem("r", "weekly_review", "Review", "Look back.", now, "/")
        assertEquals("Look back.", review.text())
    }

    // --- The stacks ---

    private fun isSummary(n: Notification) = n.flags and Notification.FLAG_GROUP_SUMMARY != 0

    @Test
    fun `tasks, events and reviews each have a stack of their own with one header`() {
        for (id in listOf("1", "2")) {
            ReminderScheduler.show(context, item("task:$id", 0))
            ReminderScheduler.show(context, item("event:$id", 0).copy(kind = "event"))
        }
        ReminderScheduler.show(context, item("weekly:1", 0).copy(kind = "weekly_review"))

        val groups = listOf(
            ReminderScheduler.CHANNEL_TASKS,
            ReminderScheduler.CHANNEL_EVENTS,
            ReminderScheduler.CHANNEL_REVIEWS,
        )
        assertEquals(groups.sorted(), summaries.map { it.group }.sorted())
        for (summary in summaries) {
            assertEquals(summary.group, summary.channelId)
            // The reminder makes the sound, not the header.
            assertEquals(Notification.GROUP_ALERT_CHILDREN, summary.groupAlertBehavior)
        }
        assertEquals(
            listOf(2, 2, 1),
            groups.map { group -> shownReminders.count { it.group == group && it.channelId == group } },
        )
    }

    @Test
    fun `events have a calendar icon and the rest the mark of the app`() {
        for ((id, kind) in listOf("task:1" to "task", "event:1" to "event", "weekly:1" to "weekly_review")) {
            ReminderScheduler.show(context, item(id, 0).copy(kind = kind))
        }
        // The reminder and the header of its stack have the same icon.
        for (n in notifications.allNotifications) {
            val icon = if (n.channelId == ReminderScheduler.CHANNEL_EVENTS) {
                R.drawable.ic_stat_event
            } else {
                R.drawable.ic_stat_reminder
            }
            assertEquals(n.channelId, icon, n.smallIcon.resId)
        }
        assertEquals(6, notifications.allNotifications.size)
    }

    @Test
    fun `the header of a stack goes away with its last task`() {
        val other = taskItem.copy(id = "task:def", taskId = "t-43")
        val event = taskItem.copy(id = "event:1", kind = "event", taskId = null)
        for (it in listOf(taskItem, other, event)) ReminderScheduler.show(context, it)

        ReminderScheduler.runTaskAction(context, taskItem, TaskOp.COMPLETE)
        assertEquals(2, summaries.size)
        ReminderScheduler.runTaskAction(context, other, TaskOp.COMPLETE)
        assertEquals(listOf(ReminderScheduler.CHANNEL_EVENTS), summaries.map { it.group })
    }

    // --- The buttons of the notification of a task ---

    private val taskItem = ReminderItem(
        "task:abc", "task", "Call Sam", "Due at 14:30", now, "/?date=2030-03-10", taskId = "t-42",
    )

    private fun shown(item: ReminderItem): Notification? = notifications.getNotification(item.id.hashCode())

    private fun bigText(n: Notification): String = n.extras.getCharSequence(Notification.EXTRA_BIG_TEXT).toString()

    @Test
    fun `the notification of a task has three buttons and the others have none`() {
        ReminderScheduler.show(context, taskItem)
        val titles = shown(taskItem)!!.actions.map { it.title.toString() }
        assertEquals(listOf("\u2705 Done", "\uD83D\uDEAB No date", "\uD83D\uDCC5 Tomorrow"), titles)

        val event = taskItem.copy(id = "event:1", kind = "event", taskId = null)
        ReminderScheduler.show(context, event)
        assertNull(shown(event)!!.actions)
        val review = taskItem.copy(id = "weekly:1", kind = "weekly_review", taskId = null)
        ReminderScheduler.show(context, review)
        assertNull(shown(review)!!.actions)
    }

    @Test
    fun `a button carries the task and the operation to the receiver`() {
        ReminderScheduler.show(context, taskItem)
        val ops = shown(taskItem)!!.actions.map { action ->
            val intent = shadowOf(action.actionIntent).savedIntent
            assertEquals(ReminderScheduler.ACTION_TASK, intent.action)
            assertEquals(taskItem, ReminderScheduler.itemOf(intent))
            intent.getStringExtra("op")
        }
        assertEquals(listOf("complete", "nodate", "tomorrow"), ops)
        // The three buttons are three different intents.
        val all = shown(taskItem)!!.actions.map { shadowOf(it.actionIntent).savedIntent.dataString }
        assertEquals(3, all.toSet().size)
    }

    @Test
    fun `an alarm that holds a task id still shows the buttons`() {
        ReminderScheduler.show(context, ReminderScheduler.itemOf(ReminderScheduler.putItem(android.content.Intent(), taskItem))!!)
        assertEquals(3, shown(taskItem)!!.actions.size)
    }

    @Test
    fun `done calls the server, takes the notification away and sets the alarms again`() {
        ReminderScheduler.show(context, taskItem)
        ReminderScheduler.runTaskAction(context, taskItem, TaskOp.COMPLETE)
        assertEquals("POST /api/v1/tasks/t-42/complete", calls.first())
        assertTrue(paths.first().endsWith("|Bearer token-1"))
        assertNull(shown(taskItem))
        // The alarms are asked for again: a task that is done has no reminder.
        assertTrue(calls.last(), calls.last().startsWith("GET /api/v1/reminders"))
    }

    @Test
    fun `no date removes the due date and tomorrow moves the task`() {
        ReminderScheduler.runTaskAction(context, taskItem, TaskOp.NO_DATE)
        assertEquals("DELETE /api/v1/tasks/t-42/schedule", calls.first())
        ReminderScheduler.runTaskAction(context, taskItem, TaskOp.TOMORROW)
        assertTrue(calls.toString(), "POST /api/v1/tasks/t-42/tomorrow" in calls)
    }

    @Test
    fun `a server that does not answer leaves the notification with the reason`() {
        actionStatus = 503
        ReminderScheduler.show(context, taskItem)
        ReminderScheduler.runTaskAction(context, taskItem, TaskOp.COMPLETE)
        val n = shown(taskItem)!!
        assertTrue(bigText(n), bigText(n).contains("Could not reach the server"))
        assertEquals(3, n.actions.size) // the person can try again
        assertEquals(listOf("POST /api/v1/tasks/t-42/complete"), calls) // and no sync after a failure
    }

    @Test
    fun `a task that is gone counts as done, but a 404 from an old server does not`() {
        actionStatus = 404
        actionBody = """{"detail": "Not found", "code": "not_found"}"""
        ReminderScheduler.show(context, taskItem)
        ReminderScheduler.runTaskAction(context, taskItem, TaskOp.COMPLETE)
        assertNull(shown(taskItem))

        // An old server has no route for tomorrow: the answer is a plain 404.
        actionBody = """{"detail": "Not Found"}"""
        ReminderScheduler.show(context, taskItem)
        ReminderScheduler.runTaskAction(context, taskItem, TaskOp.TOMORROW)
        assertTrue(bigText(shown(taskItem)!!).contains("Could not reach the server"))
    }

    @Test
    fun `a task with no due date and a login that is gone have their own messages`() {
        actionStatus = 422
        ReminderScheduler.show(context, taskItem)
        ReminderScheduler.runTaskAction(context, taskItem, TaskOp.TOMORROW)
        assertTrue(bigText(shown(taskItem)!!).contains("no due date"))

        actionStatus = 401
        ReminderScheduler.runTaskAction(context, taskItem, TaskOp.COMPLETE)
        assertTrue(bigText(shown(taskItem)!!).contains("sign in"))

        signIn(null, null)
        calls.clear()
        ReminderScheduler.runTaskAction(context, taskItem, TaskOp.COMPLETE)
        assertTrue(calls.isEmpty()) // nothing to ask without a login
        assertTrue(bigText(shown(taskItem)!!).contains("sign in"))
    }
}
