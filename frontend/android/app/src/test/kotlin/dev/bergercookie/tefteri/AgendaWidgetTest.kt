package dev.bergercookie.tefteri

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.app.AlarmManager
import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.net.ConnectivityManager
import android.os.Looper
import android.widget.ListView
import android.view.View
import android.widget.FrameLayout
import android.widget.TextView
import androidx.test.core.app.ApplicationProvider
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowAppWidgetManager
import java.net.InetAddress
import java.net.ServerSocket
import java.util.Calendar
import java.util.TimeZone

/** Runs the agenda widget on the JVM: its layouts, its arrows, its list and its requests. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class AgendaWidgetTest {
    private val context: Context = ApplicationProvider.getApplicationContext()
    private var server: ServerSocket? = null
    private val requests = mutableListOf<Pair<String, String?>>()
    private var status = 200

    /** The clock of the widget, in milliseconds: now, and a test moves it. */
    private var tick = System.currentTimeMillis()

    /** The server answers 500 to this many requests, then works again. */
    private var failFirst = 0

    private var body = """
        {"date": "2099-11-22",
         "entries": [
           {"title": "Standup", "start": "2099-11-22T08:00:00Z", "end": "2099-11-22T08:30:00Z",
            "all_day": false, "color": "#ff0000", "location": "Room 4"},
           {"title": "Holiday", "start": "2099-11-21T22:00:00Z", "end": "2099-11-22T22:00:00Z",
            "all_day": true, "color": null, "location": ""}],
         "tasks": [
           {"title": "Done thing", "status": "done", "due_at": "2099-11-22T10:00:00Z",
            "all_day": false, "project": "Home", "project_color": "#00ff00"},
           {"title": "Write report", "status": "open", "due_at": "2099-11-22T12:00:00Z",
            "all_day": false, "project": null, "project_color": null},
           {"title": "Pay rent", "status": "open", "due_at": "2099-11-21T22:00:00Z",
            "all_day": true, "project": "Home", "project_color": null}],
         "note": null}
    """.trimIndent()

    @Before
    fun setUp() {
        AgendaData.retryDelayMillis = 0
        AgendaData.clearCache(context)
        AgendaState.clock = { tick }
        TimeZone.setDefault(TimeZone.getTimeZone("Europe/Athens"))
        val http = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
        server = http
        Thread {
            while (!http.isClosed) {
                try {
                    http.accept().use { socket ->
                        val input = socket.getInputStream().bufferedReader()
                        val path = input.readLine().split(" ")[1]
                        var auth: String? = null
                        while (true) {
                            val line = input.readLine()
                            if (line.isNullOrEmpty()) break
                            if (line.startsWith("Authorization:", ignoreCase = true)) auth = line.substringAfter(":").trim()
                        }
                        synchronized(requests) { requests.add(path to auth) }
                        val failing = synchronized(requests) { if (failFirst > 0) { failFirst--; true } else false }
                        val code = if (failing) 500 else status
                        val bytes = body.toByteArray()
                        val out = socket.getOutputStream()
                        val head = if (code == 200) "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: ${bytes.size}\r\nConnection: close\r\n\r\n"
                        else "HTTP/1.1 $code Error\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                        out.write(head.toByteArray())
                        if (code == 200) out.write(bytes)
                        out.flush()
                    }
                } catch (e: Exception) {
                    // The socket was closed by the test.
                }
            }
        }.apply { isDaemon = true }.start()
        signIn("token-1", "http://127.0.0.1:${http.localPort}")
    }

    @After
    fun tearDown() {
        server?.close()
        AgendaState.clock = System::currentTimeMillis
    }

    private fun signIn(token: String?, address: String?) {
        context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE).edit()
            .apply {
                if (token == null) remove("flutter.session_token") else putString("flutter.session_token", token)
                if (address == null) remove("flutter.server_address") else putString("flutter.server_address", address)
            }.commit()
    }

    private fun texts(view: View): List<String> =
        (view as? TextView)?.let { listOf(it.text.toString()) }
            ?: ((view as? android.view.ViewGroup)?.let { g -> (0 until g.childCount).flatMap { texts(g.getChildAt(it)) } }
                ?: emptyList())

    /** Taps a view of the widget. The broadcast of the tap arrives when the main looper runs. */
    private fun click(manager: ShadowAppWidgetManager, id: Int, viewId: Int) {
        manager.getViewFor(id).findViewById<View>(viewId).performClick()
        shadowOf(Looper.getMainLooper()).idle()
    }

    private fun createWidget(): Pair<Int, ShadowAppWidgetManager> {
        val manager = shadowOf(AppWidgetManager.getInstance(context))
        val id = manager.createWidget(AgendaWidgetProvider::class.java, R.layout.tefteri_agenda_widget)
        // The launcher asks the provider to draw the widget.
        AgendaWidgetProvider().onUpdate(context, AppWidgetManager.getInstance(context), intArrayOf(id))
        return id to manager
    }

    /** What the job does, when the kept answers are old. */
    private fun sync(): Boolean {
        tick += 120_000
        return AgendaSync.run(context)
    }

    private fun day(offset: Int): String =
        AgendaData.dayKey(Calendar.getInstance().apply { add(Calendar.DAY_OF_YEAR, offset) })

    private fun paths(): List<String> = synchronized(requests) { requests.map { it.first } }

    private fun screen(id: Int) = AgendaRender.screen(context, id)
    private fun titles(id: Int) = screen(id).rows.map { it.title }

    /** What the launcher would show now. */
    private fun shown(manager: ShadowAppWidgetManager, id: Int, viewId: Int): String? {
        val view = manager.getViewFor(id).findViewById<View>(viewId)
        return if (view.visibility == View.VISIBLE) (view as TextView).text.toString() else null
    }

    private fun label(manager: ShadowAppWidgetManager, id: Int) = shown(manager, id, R.id.agenda_date)!!

    private fun scheduled(): JobInfo? =
        context.getSystemService(JobScheduler::class.java).getPendingJob(AgendaSync.JOB_ID)

    private fun event(title: String, start: Long, end: Long) =
        """{"title": "$title", "start": "${ReminderData.iso(start)}", "end": "${ReminderData.iso(end)}",
            "all_day": false, "color": "#ff0000", "location": ""}"""

    // --- What is shown ---

    @Test
    fun `the day is read with the saved login and the widget starts on its events`() {
        val (id, _) = createWidget()
        sync()
        assertEquals("/api/v1/views/day/${day(0)}", paths().first())
        assertEquals("Bearer token-1", requests.first().second)
        assertEquals(false, screen(id).tasks)
        assertEquals(setOf("Standup", "Holiday"), titles(id).toSet())
    }

    @Test
    fun `the tasks tab shows the tasks of the day in due order`() {
        val (id, manager) = createWidget()
        sync()
        click(manager, id, R.id.agenda_tab_tasks)
        assertEquals(listOf("Pay rent", "Done thing", "Write report"), titles(id))
        click(manager, id, R.id.agenda_tab_events)
        assertFalse(screen(id).tasks)
    }

    @Test
    fun `a row has its texts, and a used row view is not left faded`() {
        val old = AgendaItem(false, "Old", "09:00 - 10:00", "Room 4", 0, false, true)
        val task = AgendaItem(true, "Write", "", "Home", 0, true)
        val parent = FrameLayout(context)
        val view = AgendaRender.row(context, day(0), old).apply(context, parent)
        assertEquals(AgendaRender.PAST_ALPHA, view.alpha, 0.001f)
        // The list gives the same view to the next row.
        AgendaRender.row(context, day(0), task).reapply(context, view)
        assertEquals(1f, view.alpha, 0.001f)
        assertEquals(listOf("✓ Write", "Task · Home"), texts(view))
    }

    @Test
    fun `the whole widget inflates with its list`() {
        val (id, manager) = createWidget()
        sync()
        val view = manager.getViewFor(id)
        assertEquals(View.VISIBLE, view.findViewById<ListView>(R.id.agenda_list).visibility)
        assertNull(shown(manager, id, R.id.agenda_message))
        assertNull(shown(manager, id, R.id.agenda_note))
    }

    @Test
    @Config(sdk = [30])
    fun `the widget also works where the list is filled by the AndroidX service`() {
        val (id, manager) = createWidget()
        sync()
        click(manager, id, R.id.agenda_next)
        assertTrue(label(manager, id).startsWith("Tomorrow"))
        sync()
        assertEquals(2, titles(id).size)
        assertNull(shown(manager, id, R.id.agenda_message))
        assertFalse(scheduled() == null)
    }

    @Test
    fun `an empty view says what is missing`() {
        body = """{"entries": [], "tasks": []}"""
        val (id, manager) = createWidget()
        sync()
        assertEquals(context.getString(R.string.agenda_empty_events), shown(manager, id, R.id.agenda_message))
        click(manager, id, R.id.agenda_tab_tasks)
        assertEquals(context.getString(R.string.agenda_empty_tasks), shown(manager, id, R.id.agenda_message))
    }

    // --- The arrows ---

    @Test
    fun `the widget starts on today and the arrows move one day at a time`() {
        val (id, manager) = createWidget()
        assertTrue(label(manager, id).startsWith("Today"))
        click(manager, id, R.id.agenda_next)
        assertTrue(label(manager, id).startsWith("Tomorrow"))
        click(manager, id, R.id.agenda_next)
        assertEquals(2, AgendaState.offset(context, id))
        repeat(3) { click(manager, id, R.id.agenda_previous) }
        assertTrue(label(manager, id).startsWith("Yesterday"))
        click(manager, id, R.id.agenda_date)
        assertTrue(label(manager, id).startsWith("Today"))
        click(manager, id, R.id.agenda_next)
        click(manager, id, R.id.agenda_today)
        assertEquals(0, AgendaState.offset(context, id))
    }

    @Test
    fun `an arrow shows the new day at once, before any request`() {
        val (id, manager) = createWidget()
        sync()
        val before = paths().size
        click(manager, id, R.id.agenda_next)
        // Drawn from the phone: the day ahead was loaded already, and nothing was asked for.
        assertEquals(before, paths().size)
        assertTrue(label(manager, id).startsWith("Tomorrow"))
        assertNull(shown(manager, id, R.id.agenda_message))
        // The next one is not on the phone yet: it says so, and the job is asked to load it.
        click(manager, id, R.id.agenda_next)
        assertEquals(context.getString(R.string.agenda_loading), shown(manager, id, R.id.agenda_message))
        assertTrue(scheduled() != null)
        sync()
        assertNull(shown(manager, id, R.id.agenda_message))
    }

    @Test
    fun `the shown day is asked for first, then the days next to it, and each once`() {
        createWidget()
        sync()
        assertEquals(listOf(day(0), day(1), day(-1)).map { "/api/v1/views/day/$it" }, paths())
        AgendaSync.run(context) // the answers are current
        assertEquals(3, paths().size)
    }

    @Test
    fun `a day that was chosen on an earlier day is forgotten`() {
        val (id, _) = createWidget()
        context.getSharedPreferences("tefteri_agenda_widget", Context.MODE_PRIVATE).edit()
            .putString("shown_$id", "2000-01-05").putString("set_on_$id", "2000-01-01").commit()
        assertEquals(0, AgendaState.offset(context, id))
    }

    @Test
    fun `a chosen day stays when the widget is updated, and is on disk`() {
        val (id, manager) = createWidget()
        click(manager, id, R.id.agenda_next)
        AgendaWidgetProvider().onUpdate(context, AppWidgetManager.getInstance(context), intArrayOf(id))
        assertTrue(label(manager, id).startsWith("Tomorrow"))
        val stored = context.getSharedPreferences("tefteri_agenda_widget", Context.MODE_PRIVATE)
        assertEquals(day(1), stored.getString("shown_$id", null))
    }

    @Test
    fun `every button of every widget has an intent of its own`() {
        val (first, manager) = createWidget()
        val (second, _) = createWidget()
        click(manager, second, R.id.agenda_next)
        click(manager, second, R.id.agenda_next)
        click(manager, first, R.id.agenda_previous)
        assertEquals(2, AgendaState.offset(context, second))
        assertEquals(-1, AgendaState.offset(context, first))
        val bare = Intent(AgendaWidgetProvider.ACTION_NEXT)
            .setData(android.net.Uri.parse("tefteri-agenda://widget/$second/next"))
        assertEquals(second, AgendaWidgetProvider.widgetIdOf(bare))
    }

    @Test
    fun `a tap is sent as a foreground broadcast, so that it does not wait in a queue`() {
        val (id, _) = createWidget()
        val sent = shadowOf(AgendaRender.broadcast(context, id, AgendaWidgetProvider.ACTION_NEXT)).savedIntent
        assertTrue(sent.flags and Intent.FLAG_RECEIVER_FOREGROUND != 0)
    }

    // --- The events that are over ---

    @Test
    fun `on today the events that are over are put away until the person asks for them`() {
        val now = tick
        body = """{"entries": [${event("Over", now - 7_200_000, now - 3_600_000)},
            ${event("Coming", now + 3_600_000, now + 7_200_000)}], "tasks": []}"""
        val (id, manager) = createWidget()
        AgendaSync.run(context)
        assertEquals(listOf("Coming"), titles(id))
        assertEquals("▸ 1 earlier event", shown(manager, id, R.id.agenda_earlier))
        click(manager, id, R.id.agenda_earlier)
        assertEquals(listOf("Over", "Coming"), titles(id))
        assertEquals(context.getString(R.string.agenda_hide_earlier), shown(manager, id, R.id.agenda_earlier))
        click(manager, id, R.id.agenda_earlier)
        assertEquals(listOf("Coming"), titles(id))
        // Another day shows all its events, with no button.
        click(manager, id, R.id.agenda_previous)
        sync()
        assertEquals(2, screen(id).rows.size)
        assertNull(screen(id).earlier)
    }

    @Test
    fun `an event leaves the list when it ends, with an alarm and no new data`() {
        val now = tick
        body = """{"entries": [${event("Now", now - 60_000, now + 60_000)}], "tasks": []}"""
        val (id, _) = createWidget()
        AgendaSync.run(context)
        assertEquals(listOf("Now"), titles(id))
        val alarm = shadowOf(context.getSystemService(AlarmManager::class.java)).nextScheduledAlarm
        assertTrue(alarm!!.triggerAtMs in now..now + 61_000)
        tick += 61_000
        assertEquals(emptyList<String>(), titles(id))
        assertEquals(context.getString(R.string.agenda_no_more_events), screen(id).message)
    }

    @Test
    fun `an end is over when it is not after now`() {
        assertTrue(AgendaData.isOver(ReminderData.iso(1_000), 1_000))
        assertTrue(!AgendaData.isOver(ReminderData.iso(5_000), 1_000))
        assertTrue(!AgendaData.isOver("", 1_000))
    }

    // --- The job ---

    @Test
    fun `the job waits for a network and is tried again later when it fails`() {
        createWidget()
        val job = scheduled()!!
        assertEquals(AgendaSyncService::class.java.name, job.service.className)
        assertEquals(JobInfo.NETWORK_TYPE_ANY, job.networkType)
        assertEquals(JobInfo.BACKOFF_POLICY_EXPONENTIAL, job.backoffPolicy)
        assertTrue(job.isExpedited)
    }

    @Test
    fun `no job is scheduled when there is no widget`() {
        AgendaSync.request(context)
        assertNull(scheduled())
    }

    @Test
    fun `a request that fails is tried again before the run gives up`() {
        failFirst = AgendaData.ATTEMPTS - 1
        val (id, _) = createWidget()
        assertTrue(sync())
        assertEquals(2, titles(id).size)
        assertNull(screen(id).note)
    }

    @Test
    fun `when the server cannot be reached the last list stays, with a note, and the job runs again`() {
        val (id, manager) = createWidget()
        sync()
        status = 503
        assertFalse(sync())
        assertEquals(2, titles(id).size)
        assertTrue(shown(manager, id, R.id.agenda_note)!!.startsWith("Could not update"))
        status = 200
        assertTrue(sync())
        assertNull(shown(manager, id, R.id.agenda_note))
    }

    @Test
    fun `a day that was never loaded says that it could not load`() {
        status = 503
        val (id, manager) = createWidget()
        assertFalse(sync())
        assertEquals(context.getString(R.string.agenda_failed), shown(manager, id, R.id.agenda_message))
    }

    @Test
    fun `with no network a day that is not on the phone says so`() {
        shadowOf(context.getSystemService(ConnectivityManager::class.java)).setActiveNetworkInfo(null)
        val (id, manager) = createWidget()
        assertEquals(context.getString(R.string.agenda_no_network), shown(manager, id, R.id.agenda_message))
    }

    @Test
    fun `what was failed stays known after the process is gone`() {
        val (id, _) = createWidget()
        sync()
        status = 503
        sync()
        // Nothing but the disk says so: a new process reads the same.
        val cache = context.getSharedPreferences("tefteri_agenda_cache", Context.MODE_PRIVATE)
        assertTrue(cache.contains("failed_${day(0)}"))
        assertTrue(screen(id).note != null)
    }

    @Test
    fun `the refresh button asks the server even when the day is current`() {
        val (id, manager) = createWidget()
        sync()
        val before = paths().size
        tick += 1_000
        click(manager, id, R.id.agenda_refresh)
        AgendaSync.run(context)
        assertTrue(paths().size > before)
    }

    @Test
    fun `leaving the app asks for the days again`() {
        createWidget()
        sync()
        val before = paths().size
        tick += 1_000
        AgendaWidgetProvider.appLeft(context)
        AgendaSync.run(context)
        assertEquals(before + 3, paths().size)
    }

    // --- The login ---

    @Test
    fun `without a login the widget asks the person to sign in`() {
        signIn(null, null)
        val (id, manager) = createWidget()
        sync()
        assertEquals(context.getString(R.string.agenda_sign_in), shown(manager, id, R.id.agenda_message))
        assertEquals(emptyList<String>(), paths())
    }

    @Test
    fun `a refused login asks to sign in, forgets the lists, and a new login shows the day`() {
        val (id, manager) = createWidget()
        sync()
        status = 401
        sync()
        assertEquals(context.getString(R.string.agenda_sign_in), shown(manager, id, R.id.agenda_message))
        assertNull(AgendaData.kept(context, day(0)))
        val before = paths().size
        sync()
        assertEquals("a refused login is not sent again", before, paths().size)
        status = 200
        signIn("token-2", "http://127.0.0.1:${server!!.localPort}")
        sync()
        assertEquals(2, titles(id).size)
    }

    @Test
    fun `signing out or changing the account forgets the kept lists`() {
        createWidget()
        sync()
        signIn("token-2", "http://127.0.0.1:${server!!.localPort}")
        AgendaData.signedIn(context)
        assertNull(AgendaData.kept(context, day(0)))
        sync()
        signIn(null, null)
        AgendaData.signedIn(context)
        assertNull(AgendaData.kept(context, day(0)))
    }

    // --- Links, the answer and the declarations ---

    @Test
    fun `a row opens its task or event in the app, and an old row opens the day`() {
        val task = AgendaItem(true, "Write", "", "", 0, false, false, "t-1")
        val event = AgendaItem(false, "Standup", "", "", 0, false, false, "e 2")
        val old = AgendaItem(true, "Old", "", "", 0, false, false, "")
        assertEquals("tefteri://app/?date=2026-11-22&task=t-1", AgendaRender.rowLink("2026-11-22", task).toString())
        assertEquals("tefteri://app/?date=2026-11-22&event=e%202", AgendaRender.rowLink("2026-11-22", event).toString())
        assertEquals("tefteri://app/?date=2026-11-22", AgendaRender.rowLink("2026-11-22", old).toString())
    }

    @Test
    fun `the plus button opens the app on the add menu for the shown day`() {
        val (id, manager) = createWidget()
        click(manager, id, R.id.agenda_add)
        val started = shadowOf(context as android.app.Application).nextStartedActivity
        assertEquals("tefteri://app/?date=${day(0)}&add=menu", started.dataString)
        assertEquals(MainActivity::class.java.name, started.component?.className)
    }

    @Test
    fun `the ids of the answer reach the rows`() {
        body = body.replace("\"title\": \"Standup\"", "\"id\": \"e-9\", \"title\": \"Standup\"")
        val loaded = AgendaData.parse(body) as AgendaResult.Loaded
        assertEquals("e-9", loaded.items.first { it.title == "Standup" }.id)
    }

    @Test
    fun `the tasks are in due order, ties go by title, and a task with no date is last`() {
        val loaded = AgendaData.parse(
            """{"entries": [], "tasks": [
              {"title": "No date", "status": "open", "due_at": null, "all_day": false},
              {"title": "b same", "status": "open", "due_at": "2026-11-22T12:00:00Z", "all_day": false},
              {"title": "Late", "status": "done", "due_at": "2026-11-22T18:00:00Z", "all_day": false},
              {"title": "A same", "status": "open", "due_at": "2026-11-22T12:00:00Z", "all_day": false},
              {"title": "Early", "status": "open", "due_at": "2026-11-22T06:30:00.250000Z", "all_day": false}]}""",
        ) as AgendaResult.Loaded
        assertEquals(listOf("Early", "A same", "b same", "Late", "No date"), loaded.items.map { it.title })
    }

    @Test
    fun `the picker preview inflates and shows a day`() {
        val preview = android.view.LayoutInflater.from(context)
            .inflate(R.layout.tefteri_agenda_preview, FrameLayout(context), false)
        val shown = texts(preview)
        assertTrue(shown.toString(), shown.any { it.startsWith("Today") })
        assertTrue(shown.toString(), shown.any { it.contains("Team meeting") })
    }

    @Test
    fun `both widgets are declared as providers, and the job needs the system to start it`() {
        val manager = context.packageManager
        val names = manager.queryBroadcastReceivers(
            Intent(AppWidgetManager.ACTION_APPWIDGET_UPDATE).setPackage(context.packageName),
            android.content.pm.PackageManager.GET_META_DATA,
        ).map { it.activityInfo.name }.toSet()
        assertTrue(names.toString(), "dev.bergercookie.tefteri.AgendaWidgetProvider" in names)
        assertTrue(names.toString(), "dev.bergercookie.tefteri.NavWidgetProvider" in names)
        val job = manager.getServiceInfo(android.content.ComponentName(context, AgendaSyncService::class.java), 0)
        assertEquals("android.permission.BIND_JOB_SERVICE", job.permission)
    }
}
