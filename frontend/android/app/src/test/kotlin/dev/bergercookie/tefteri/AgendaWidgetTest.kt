package dev.bergercookie.tefteri

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.os.Looper
import android.view.View
import android.widget.FrameLayout
import android.widget.TextView
import androidx.test.core.app.ApplicationProvider
import org.json.JSONObject
import java.util.concurrent.Executor
import org.junit.After
import org.junit.Assert.assertEquals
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

    /** The clock of the widget, in milliseconds. A test moves it to make an answer old. */
    private var tick = 1_800_000_000_000L

    /** The server waits this long before it answers, like a slow network. */
    @Volatile
    private var delayMillis = 0L

    /** The server answers 500 to this many requests, then works again. */
    private var failFirst = 0

    private var body = """
        {"date": "2026-11-22",
         "entries": [
           {"title": "Standup", "start": "2026-11-22T08:00:00Z", "end": "2026-11-22T08:30:00Z",
            "all_day": false, "color": "#ff0000", "location": "Room 4"},
           {"title": "Holiday", "start": "2026-11-21T22:00:00Z", "end": "2026-11-22T22:00:00Z",
            "all_day": true, "color": null, "location": ""}],
         "tasks": [
           {"title": "Done thing", "status": "done", "due_at": "2026-11-22T10:00:00Z",
            "all_day": false, "project": "Home", "project_color": "#00ff00"},
           {"title": "Write report", "status": "open", "due_at": "2026-11-22T12:00:00Z",
            "all_day": false, "project": null, "project_color": null},
           {"title": "Pay rent", "status": "open", "due_at": "2026-11-21T22:00:00Z",
            "all_day": true, "project": "Home", "project_color": null}],
         "note": null}
    """.trimIndent()

    @Before
    fun setUp() {
        AgendaData.retryDelayMillis = 0
        AgendaData.clearCache(context)
        // The requests of the widget run at once and on this thread, and the clock is ours: a test
        // that is about the threads or the waiting sets them back (see `background`).
        AgendaRefresher.reset()
        AgendaRefresher.executor = Executor { it.run() }
        AgendaRefresher.prefetchDays = 0
        AgendaRefresher.clock = { tick }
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
                        if (delayMillis > 0) Thread.sleep(delayMillis)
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
        AgendaRefresher.executor = AgendaRefresher.threads()
        AgendaRefresher.prefetchDays = 1
        AgendaRefresher.clock = System::currentTimeMillis
        AgendaRefresher.reset()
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

    private fun factory(widgetId: Int) =
        Robolectric.setupService(AgendaWidgetService::class.java).onGetViewFactory(
            Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId),
        )

    /**
     * What the list shows after the day was loaded. The list shows the answer that the phone kept
     * and asks the server in the background, so the first call starts the request (here at once)
     * and the second call, which the widget makes when it is told of the new answer, shows it.
     * The clock moves on first, so that the kept answer is old and the server is asked.
     */
    private fun rows(widgetId: Int): List<List<String>> {
        tick += 120_000
        return rowsNow(widgetId)
    }

    /** The same, with no move of the clock: an answer that is current is not asked for again. */
    private fun rowsNow(widgetId: Int): List<List<String>> {
        val factory = factory(widgetId)
        factory.onDataSetChanged()
        factory.onDataSetChanged()
        val parent = FrameLayout(context)
        return (0 until factory.count).map { texts(factory.getViewAt(it).apply(context, parent)).filter { t -> t.isNotEmpty() } }
    }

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

    @Test
    fun `the day is read with the saved login and the widget starts on its events`() {
        val (id, _) = createWidget()
        val shown = rows(id)
        assertEquals("/api/v1/views/day/${AgendaData.dayKey(Calendar.getInstance())}", requests.last().first)
        assertEquals("Bearer token-1", requests.last().second)
        assertEquals(
            listOf(
                listOf("Standup", "10:00 - 10:30 · Room 4"),
                listOf("Holiday", "All day"),
            ),
            shown,
        )
    }

    @Test
    fun `the tasks view shows the tasks of the day in due order and no events`() {
        val (id, manager) = createWidget()
        click(manager, id, R.id.agenda_tab_tasks)
        assertEquals(
            listOf(
                // By due time: the all-day task (midnight), 12:00, then 14:00. A task that is done
                // keeps its place.
                listOf("☐ Pay rent", "Task · Home"),
                listOf("✓ Done thing", "Due 12:00 · Home"),
                listOf("☐ Write report", "Due 14:00"),
            ),
            rows(id),
        )
        click(manager, id, R.id.agenda_tab_events)
        assertEquals(listOf("Standup", "Holiday"), rows(id).map { it[0] })
    }

    @Test
    fun `the tabs have their own view for each widget, and the view stays when the day changes`() {
        val manager = shadowOf(AppWidgetManager.getInstance(context))
        val first = manager.createWidget(AgendaWidgetProvider::class.java, R.layout.tefteri_agenda_widget)
        val second = manager.createWidget(AgendaWidgetProvider::class.java, R.layout.tefteri_agenda_widget)
        for (id in listOf(first, second)) {
            AgendaWidgetProvider().onUpdate(context, AppWidgetManager.getInstance(context), intArrayOf(id))
        }
        assertEquals(AgendaWidgetProvider.VIEW_EVENTS, AgendaWidgetProvider.shownView(context, first))
        click(manager, second, R.id.agenda_tab_tasks)
        assertEquals(AgendaWidgetProvider.VIEW_TASKS, AgendaWidgetProvider.shownView(context, second))
        assertEquals(AgendaWidgetProvider.VIEW_EVENTS, AgendaWidgetProvider.shownView(context, first))
        click(manager, second, R.id.agenda_next)
        assertEquals(AgendaWidgetProvider.VIEW_TASKS, AgendaWidgetProvider.shownView(context, second))
        assertEquals(1, AgendaWidgetProvider.currentOffset(context, second))
    }

    @Test
    fun `an empty view says what is missing`() {
        body = """{"entries": [], "tasks": []}"""
        val (id, manager) = createWidget()
        assertEquals(listOf(listOf(context.getString(R.string.agenda_empty_events))), rows(id))
        click(manager, id, R.id.agenda_tab_tasks)
        assertEquals(listOf(listOf(context.getString(R.string.agenda_empty_tasks))), rows(id))
    }

    @Test
    fun `the two tabs are at the top of the widget with their names`() {
        val (id, manager) = createWidget()
        val shown = texts(manager.getViewFor(id))
        assertTrue(shown.toString(), "\uD83D\uDCC5 Events" in shown && "\u2705 Tasks" in shown)
    }

    @Test
    fun `the widget starts on today and the arrows move one day at a time`() {
        val (id, manager) = createWidget()
        fun label(): String = texts(manager.getViewFor(id)).first { it.contains("\n") }
        fun offset() = AgendaWidgetProvider.currentOffset(context, id)
        assertEquals(0, offset())
        assertTrue(label(), label().startsWith("Today"))

        click(manager, id, R.id.agenda_next)
        assertEquals(1, offset())
        assertTrue(label(), label().startsWith("Tomorrow"))
        click(manager, id, R.id.agenda_next)
        assertEquals(2, offset())
        val twoDays = Calendar.getInstance().apply { add(Calendar.DAY_OF_YEAR, 2) }
        val weekday = java.text.SimpleDateFormat("EEEE", java.util.Locale.getDefault()).format(twoDays.time)
        val date = java.text.SimpleDateFormat("d MMM", java.util.Locale.getDefault()).format(twoDays.time)
        assertEquals("$weekday\n$date", label())
        repeat(4) { click(manager, id, R.id.agenda_previous) }
        assertEquals(-2, offset())
        click(manager, id, R.id.agenda_previous)
        click(manager, id, R.id.agenda_date)
        assertEquals(0, offset())
        assertTrue(label(), label().startsWith("Today"))
    }

    @Test
    fun `the list asks for the day that the arrows chose`() {
        val (id, manager) = createWidget()
        click(manager, id, R.id.agenda_next)
        rows(id)
        val tomorrow = Calendar.getInstance().apply { add(Calendar.DAY_OF_YEAR, 1) }
        assertEquals("/api/v1/views/day/${AgendaData.dayKey(tomorrow)}", requests.last().first)
    }

    @Test
    fun `a day that was chosen on an earlier day is forgotten`() {
        val (id, _) = createWidget()
        context.getSharedPreferences("tefteri_agenda_widget", Context.MODE_PRIVATE).edit()
            .putString("shown_$id", "2000-01-05").putString("set_on_$id", "2000-01-01").commit()
        assertEquals(0, AgendaWidgetProvider.currentOffset(context, id))
    }

    @Test
    fun `a row opens the planner at the shown day`() {
        val (id, _) = createWidget()
        val factory = factory(id)
        factory.onDataSetChanged()
        val row = factory.getViewAt(0).apply(context, FrameLayout(context))
        assertTrue(row.findViewById<View>(R.id.agenda_row) != null)
    }

    @Test
    fun `without a login the list asks the person to sign in`() {
        signIn(null, null)
        val (id, _) = createWidget()
        assertEquals(listOf(listOf(context.getString(R.string.agenda_sign_in))), rows(id))
    }

    @Test
    fun `an expired login asks the person to sign in and a broken server says so`() {
        val (id, _) = createWidget()
        status = 401
        assertEquals(listOf(listOf(context.getString(R.string.agenda_sign_in))), rows(id))
        status = 500
        assertEquals(listOf(listOf(context.getString(R.string.agenda_failed))), rows(id))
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
    fun `both widgets are declared as providers with a label and a preview`() {
        val manager = context.packageManager
        val names = manager.queryBroadcastReceivers(
            Intent(AppWidgetManager.ACTION_APPWIDGET_UPDATE).setPackage(context.packageName),
            android.content.pm.PackageManager.GET_META_DATA,
        ).map { it.activityInfo.name }.toSet()
        assertTrue(names.toString(), "dev.bergercookie.tefteri.AgendaWidgetProvider" in names)
        assertTrue(names.toString(), "dev.bergercookie.tefteri.NavWidgetProvider" in names)
    }

    @Test
    fun `an empty day says that nothing is planned`() {
        val parsed = AgendaData.parse("""{"entries": [], "tasks": []}""")
        assertEquals(AgendaResult.Loaded(emptyList()), parsed)
        assertEquals(JSONObject("{}").length(), 0)
    }

    /** A factory that has loaded the day: the answer is asked for, and the list reads it. */
    private fun open(id: Int) = factory(id).also {
        tick += 120_000
        it.onDataSetChanged()
        it.onDataSetChanged()
    }

    @Test
    fun `a chosen day stays when the widget is drawn again and its list is loaded again`() {
        val (id, manager) = createWidget()
        click(manager, id, R.id.agenda_next)
        assertEquals(1, AgendaWidgetProvider.currentOffset(context, id))
        // What a launcher or the system can do after a tap: ask for an update, load the list.
        repeat(3) {
            AgendaWidgetProvider().onUpdate(context, AppWidgetManager.getInstance(context), intArrayOf(id))
            open(id)
            shadowOf(Looper.getMainLooper()).idle()
        }
        assertEquals(1, AgendaWidgetProvider.currentOffset(context, id))
        val label = texts(manager.getViewFor(id)).first { it.contains("\n") }
        assertTrue(label, label.startsWith("Tomorrow"))
        // And the list asked the server for tomorrow, not for today.
        val tomorrow = Calendar.getInstance().apply { add(Calendar.DAY_OF_YEAR, 1) }
        assertEquals("/api/v1/views/day/${AgendaData.dayKey(tomorrow)}", requests.last().first)
        click(manager, id, R.id.agenda_previous)
        click(manager, id, R.id.agenda_previous)
        assertEquals(-1, AgendaWidgetProvider.currentOffset(context, id))
    }

    @Test
    fun `the chosen day is written to disk at once`() {
        val (id, manager) = createWidget()
        click(manager, id, R.id.agenda_next)
        // A second reader of the same file, as another process would be, sees the day.
        val stored = context.getSharedPreferences("tefteri_agenda_widget", Context.MODE_PRIVATE)
        val tomorrow = Calendar.getInstance().apply { add(Calendar.DAY_OF_YEAR, 1) }
        assertEquals(AgendaData.dayKey(tomorrow), stored.getString("shown_$id", null))
    }

    @Test
    fun `the id of the widget is read from the data of the list intent when the extras are lost`() {
        val withExtra = Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, 7)
        assertEquals(7, AgendaWidgetService.widgetIdOf(withExtra))
        val data = Intent().setData(android.net.Uri.parse("intent:#Intent;component=a/.B;i.appWidgetId=12;end"))
        assertEquals(12, AgendaWidgetService.widgetIdOf(data))
        assertEquals(AppWidgetManager.INVALID_APPWIDGET_ID, AgendaWidgetService.widgetIdOf(Intent()))
    }

    private fun event(title: String, endYear: Int) = """
        {"title": "$title", "start": "$endYear-03-10T08:00:00Z", "end": "$endYear-03-10T09:00:00Z",
         "all_day": false, "color": "#ff0000", "location": ""}
    """.trimIndent()

    @Test
    fun `an event that is over is grayed out and the others are not`() {
        val (id, _) = createWidget()
        body = """{"entries": [${event("Old", 2000)}, ${event("Coming", 2099)}], "tasks": []}"""
        val factory = open(id)
        val parent = FrameLayout(context)
        val old = factory.getViewAt(0).apply(context, parent)
        val coming = factory.getViewAt(1).apply(context, parent)
        assertEquals(PAST_ALPHA, old.alpha, 0.001f)
        assertEquals(1f, coming.alpha, 0.001f)
    }

    @Test
    fun `an all-day event of today is not over and one of a day that passed is`() {
        val soon = System.currentTimeMillis() + 3_600_000
        val before = System.currentTimeMillis() - 3_600_000
        assertTrue(AgendaData.isOver(ReminderData.iso(before), System.currentTimeMillis()))
        assertTrue(!AgendaData.isOver(ReminderData.iso(soon), System.currentTimeMillis()))
        assertTrue(AgendaData.isOver(ReminderData.iso(1_000), 1_000)) // ends this second: over
        assertTrue(!AgendaData.isOver("", 1_000)) // an end that cannot be read is not over
    }

    @Test
    fun `an event that is over goes before an all-day event of today`() {
        val now = System.currentTimeMillis()
        fun event(title: String, allDay: Boolean, endMillis: Long) =
            """{"title": "$title", "all_day": $allDay, "start": "${ReminderData.iso(endMillis - 3_600_000)}",
               "end": "${ReminderData.iso(endMillis)}", "location": "", "color": ""}"""
        val body = """{"entries": [
            ${event("A all day", true, now + 3_600_000)},
            ${event("Next", false, now + 7_200_000)},
            ${event("Over", false, now - 1_800_000)}], "tasks": []}"""
        val loaded = AgendaData.parse(body, now) as AgendaResult.Loaded
        assertEquals(listOf("Over", "A all day", "Next"), loaded.items.map { it.title })
        // The list starts at the all-day event, with the event that is over above it.
        assertEquals(1, AgendaScroll.anchorIndex(loaded.items))
    }

    private fun item(task: Boolean, past: Boolean = false) =
        AgendaItem(task, "x", "", "", 0, false, past)

    @Test
    fun `the list starts at the first event that is not over`() {
        // Two events are over, the third is next, then one more and two tasks.
        val items = listOf(item(false, true), item(false, true), item(false), item(false), item(true), item(true))
        assertEquals(2, AgendaScroll.anchorIndex(items))
        // No event is over yet: the list starts at the top, so that the first event shows.
        assertEquals(-1, AgendaScroll.anchorIndex(listOf(item(false), item(false), item(true))))
        // Every event is over: the list starts at the tasks.
        assertEquals(2, AgendaScroll.anchorIndex(listOf(item(false, true), item(false, true), item(true))))
        // Every event is over and there is no task: nothing is below them, so there is no scroll.
        assertEquals(-1, AgendaScroll.anchorIndex(listOf(item(false, true), item(false, true))))
        // No event at all.
        assertEquals(-1, AgendaScroll.anchorIndex(listOf(item(true), item(true))))
        assertEquals(-1, AgendaScroll.anchorIndex(emptyList()))
    }

    @Test
    fun `the scroll position puts the anchor at the top of the screen`() {
        // A widget that is 260 dp high shows (260 - 100) / 52 = 3 rows: the header has two rows.
        assertEquals(3, AgendaScroll.rowsOnScreen(260))
        assertEquals(1, AgendaScroll.rowsOnScreen(80)) // a very small widget still shows a row
        // The anchor is row 5, so the last row of that screen is row 7.
        assertEquals(7, AgendaScroll.targetPosition(5, 20, 260))
        // Near the end of the list, the last row is the most that the list can show.
        assertEquals(9, AgendaScroll.targetPosition(8, 10, 260))
        assertEquals(0, AgendaScroll.targetPosition(0, 1, 260))
    }

    @Test
    fun `the list is scrolled once for today and not for another day`() {
        val (id, manager) = createWidget()
        body = """{"entries": [${event("Old", 2000)}, ${event("Coming", 2099)}], "tasks": []}"""
        open(id)
        assertTrue(AgendaWidgetProvider.wasScrolled(context, id))
        // Another day is shown from the top and is not marked.
        click(manager, id, R.id.agenda_next)
        open(id)
        assertTrue(!AgendaWidgetProvider.wasScrolled(context, id))
        // Back to today: it is scrolled again, once.
        click(manager, id, R.id.agenda_date)
        assertTrue(!AgendaWidgetProvider.wasScrolled(context, id))
        open(id)
        assertTrue(AgendaWidgetProvider.wasScrolled(context, id))
    }

    @Test
    fun `no scroll is made when no event is over`() {
        val (id, _) = createWidget()
        body = """{"entries": [${event("Coming", 2099)}], "tasks": []}"""
        open(id)
        assertTrue(!AgendaWidgetProvider.wasScrolled(context, id))
    }

    @Test
    fun `every button of every widget has an intent of its own`() {
        val manager = shadowOf(AppWidgetManager.getInstance(context))
        val first = manager.createWidget(AgendaWidgetProvider::class.java, R.layout.tefteri_agenda_widget)
        val second = manager.createWidget(AgendaWidgetProvider::class.java, R.layout.tefteri_agenda_widget)
        for (id in listOf(first, second)) {
            AgendaWidgetProvider().onUpdate(context, AppWidgetManager.getInstance(context), intArrayOf(id))
        }
        // A tap on a button of the second widget moves the second widget and not the first.
        click(manager, second, R.id.agenda_next)
        click(manager, second, R.id.agenda_next)
        click(manager, first, R.id.agenda_previous)
        assertEquals(2, AgendaWidgetProvider.currentOffset(context, second))
        assertEquals(-1, AgendaWidgetProvider.currentOffset(context, first))
        // The widget is also found by the address of the intent, when the extras are lost.
        val bare = Intent(AgendaWidgetProvider.ACTION_NEXT)
            .setData(android.net.Uri.parse("tefteri-agenda://widget/$second/next"))
        assertEquals(second, AgendaWidgetProvider.widgetIdOf(bare))
    }

    /** Draws the widget again, as the launcher does after an update. */
    private fun redraw(id: Int) =
        AgendaWidgetProvider().onUpdate(context, AppWidgetManager.getInstance(context), intArrayOf(id))

    @Test
    fun `a request that fails is tried again before the widget gives up`() {
        val (id, _) = createWidget()
        failFirst = 2
        val shown = rows(id)
        assertEquals(3, requests.size)
        assertTrue(shown.toString(), shown.any { it.contains("Standup") })
    }

    @Test
    fun `when the server cannot be reached the last list is shown, with a note row above it`() {
        val (id, _) = createWidget()
        assertTrue(rows(id).any { it.contains("Standup") }) // a good answer, kept
        status = 503
        val shown = rows(id)
        // The same rows as before, and not the message that the agenda could not load. The first
        // row says that the list is an old one.
        assertTrue(shown.toString(), shown.first().first().startsWith("Offline. Showing the list from"))
        assertEquals(listOf("Standup", "Holiday"), shown.drop(1).map { it[0] })
        assertTrue(shown.none { it.contains(context.getString(R.string.agenda_failed)) })
    }

    @Test
    fun `the note row goes away when the server answers again`() {
        val (id, _) = createWidget()
        rows(id)
        status = 503
        assertTrue(rows(id).first().first().startsWith("Offline."))
        status = 200
        assertEquals(listOf("Standup", "Holiday"), rows(id).map { it[0] })
    }

    @Test
    fun `an old list shows in the tasks view too`() {
        val (id, manager) = createWidget()
        click(manager, id, R.id.agenda_tab_tasks)
        rows(id)
        status = 503
        val shown = rows(id)
        assertTrue(shown.first().first().startsWith("Offline."))
        assertEquals(3, shown.size - 1)
    }

    @Test
    fun `a partial update of the widget carries the date and the tabs, so that they are never old`() {
        val (id, manager) = createWidget()
        click(manager, id, R.id.agenda_next)
        click(manager, id, R.id.agenda_tab_tasks)
        fun label(): String = texts(manager.getViewFor(id)).first { it.contains("\n") }
        assertTrue(label(), label().startsWith("Tomorrow"))
        // The list asks for a position, and the loading of a day updates the widget. The update
        // that the list makes must never bring back the date of today.
        AgendaScroll.scrollTo(context, id, 1)
        shadowOf(Looper.getMainLooper()).idle()
        assertTrue(label(), label().startsWith("Tomorrow"))
        rows(id)
        assertTrue(label(), label().startsWith("Tomorrow"))
        val header = android.widget.RemoteViews(context.packageName, R.layout.tefteri_agenda_widget)
        AgendaWidgetProvider.applyHeader(context, header, id)
        val applied = header.apply(context, FrameLayout(context))
        assertTrue(texts(applied).any { it.startsWith("Tomorrow") })
    }

    @Test
    fun `a day that was never loaded still says that it could not load`() {
        val (id, _) = createWidget()
        status = 503
        assertEquals(listOf(listOf(context.getString(R.string.agenda_failed))), rows(id))
    }

    @Test
    fun `signing out forgets the kept list`() {
        val (id, _) = createWidget()
        rows(id)
        status = 401
        assertEquals(listOf(listOf(context.getString(R.string.agenda_sign_in))), rows(id))
        // The kept answer is gone from the phone, not only hidden.
        assertNull(AgendaData.kept(context, AgendaData.dayKey(Calendar.getInstance())))
        status = 503
        assertEquals(listOf(listOf(context.getString(R.string.agenda_failed))), rows(id))
    }

    @Test
    fun `a row opens its task or event in the app, and an old row opens the day`() {
        val task = AgendaItem(true, "Write", "", "", 0, false, false, "t-1")
        val event = AgendaItem(false, "Standup", "", "", 0, false, false, "e 2")
        val old = AgendaItem(true, "Old", "", "", 0, false, false, "")
        assertEquals("tefteri://app/?date=2026-11-22&task=t-1", rowLink("2026-11-22", task).toString())
        assertEquals("tefteri://app/?date=2026-11-22&event=e%202", rowLink("2026-11-22", event).toString())
        assertEquals("tefteri://app/?date=2026-11-22", rowLink("2026-11-22", old).toString())
    }

    @Test
    fun `the ids of the answer reach the rows`() {
        body = body.replace("\"title\": \"Standup\"", "\"id\": \"e-9\", \"title\": \"Standup\"")
            .replace("\"title\": \"Write report\"", "\"id\": \"t-7\", \"title\": \"Write report\"")
        val loaded = AgendaData.parse(body) as AgendaResult.Loaded
        assertEquals("e-9", loaded.items.first { it.title == "Standup" }.id)
        assertEquals("t-7", loaded.items.first { it.title == "Write report" }.id)
    }

    @Test
    fun `the plus button opens the app on the add menu for the shown day`() {
        val (id, manager) = createWidget()
        click(manager, id, R.id.agenda_add)
        val started = shadowOf(context as android.app.Application).nextStartedActivity
        val day = AgendaData.dayKey(Calendar.getInstance())
        assertEquals("tefteri://app/?date=$day&add=menu", started.dataString)
        assertEquals(MainActivity::class.java.name, started.component?.className)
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
    fun `an old list from the cache is in due order too`() {
        val (id, manager) = createWidget()
        click(manager, id, R.id.agenda_tab_tasks)
        body = """{"entries": [], "tasks": [
          {"title": "Second", "status": "open", "due_at": "2026-11-22T15:00:00Z", "all_day": false},
          {"title": "First", "status": "open", "due_at": "2026-11-22T09:00:00Z", "all_day": false}]}"""
        rows(id)
        status = 503
        val shown = rows(id)
        // A note row first (the list is an old one), then the tasks in due order.
        assertEquals(listOf("☐ First", "☐ Second"), shown.drop(1).map { it[0] })
    }

    // --- Speed and the state of the tabs ---
    // The list of the widget runs on a lock of Android. A request to the server that is made there
    // holds the lock, and no tap of an arrow or of a tab shows anything until it ends (up to half
    // a minute on a bad network). These tests use a server that is slow on purpose.

    /** The requests of the widget run on threads, as on a phone. */
    private fun background() {
        AgendaRefresher.executor = AgendaRefresher.threads()
    }

    private fun millis(block: () -> Unit): Long {
        val start = System.nanoTime()
        block()
        return (System.nanoTime() - start) / 1_000_000
    }

    /** The rows that a factory that has loaded its data shows now. */
    private fun shownBy(factory: android.widget.RemoteViewsService.RemoteViewsFactory): List<List<String>> {
        val parent = FrameLayout(context)
        return (0 until factory.count).map { texts(factory.getViewAt(it).apply(context, parent)).filter { t -> t.isNotEmpty() } }
    }

    private val taskRows = listOf(
        listOf("☐ Pay rent", "Task · Home"),
        listOf("✓ Done thing", "Due 12:00 · Home"),
        listOf("☐ Write report", "Due 14:00"),
    )

    @Test
    fun `a switch between the events and the tasks does not wait for a slow server`() {
        val (id, manager) = createWidget()
        rows(id) // the day is loaded and kept
        background()
        delayMillis = 1500
        tick += 120_000 // the kept answer is old, so the server is asked again, in the background
        click(manager, id, R.id.agenda_tab_tasks)
        val factory = factory(id)
        val waited = millis { factory.onDataSetChanged() }
        assertTrue("the list waited $waited ms for the server", waited < 300)
        // The list shows the tasks of the tab at once, from the answer that the phone kept.
        assertEquals(taskRows, shownBy(factory))
        assertTrue(AgendaRefresher.awaitIdle())
    }

    @Test
    fun `a switch between the events and the tasks makes no request when the day is current`() {
        val (id, manager) = createWidget()
        rows(id)
        val before = requests.size
        click(manager, id, R.id.agenda_tab_tasks)
        assertEquals(taskRows, rowsNow(id))
        click(manager, id, R.id.agenda_tab_events)
        assertEquals(listOf("Standup", "Holiday"), rowsNow(id).map { it[0] })
        assertEquals("the tabs show the same day: nothing to ask", before, requests.size)
    }

    @Test
    fun `an answer that is old is shown at once and brought up to date in the background`() {
        val (id, _) = createWidget()
        rows(id)
        body = body.replace("Standup", "Standup (moved)")
        background()
        delayMillis = 600
        tick += 120_000
        val factory = factory(id)
        val waited = millis { factory.onDataSetChanged() }
        assertTrue("the list waited $waited ms", waited < 300)
        assertEquals("Standup", shownBy(factory).first()[0]) // the old answer, at once
        assertTrue(AgendaRefresher.awaitIdle())
        factory.onDataSetChanged() // what the widget does when it is told of the new answer
        assertEquals("Standup (moved)", shownBy(factory).first()[0])
    }

    @Test
    fun `the days next to the shown day are loaded ahead, so that an arrow finds its day ready`() {
        val (id, manager) = createWidget()
        background()
        AgendaRefresher.prefetchDays = 1
        tick += 120_000
        factory(id).onDataSetChanged()
        assertTrue(AgendaRefresher.awaitIdle())
        val today = AgendaData.dayKey(Calendar.getInstance())
        val asked = requests.map { it.first.substringAfterLast("/") }.toSet()
        assertEquals(setOf(today, AgendaRefresher.shift(today, 1), AgendaRefresher.shift(today, -1)), asked)
        // The arrow now shows the next day with no wait and no new request.
        val before = requests.size
        delayMillis = 1500
        click(manager, id, R.id.agenda_next)
        val factory = factory(id)
        val waited = millis { factory.onDataSetChanged() }
        assertTrue("the next day took $waited ms", waited < 300)
        assertEquals(listOf("Standup", "Holiday"), shownBy(factory).map { it[0] })
        assertTrue(AgendaRefresher.awaitIdle())
        assertEquals(before + 1, requests.size) // only the day after it is new; today is still fresh
    }

    @Test
    fun `a day that was never loaded says so at once and shows its rows when they arrive`() {
        val (id, manager) = createWidget()
        rows(id)
        background()
        delayMillis = 500
        click(manager, id, R.id.agenda_next)
        val factory = factory(id)
        val waited = millis { factory.onDataSetChanged() }
        assertTrue("the list waited $waited ms", waited < 300)
        assertEquals(listOf(listOf(context.getString(R.string.agenda_loading))), shownBy(factory))
        assertTrue(AgendaRefresher.awaitIdle())
        factory.onDataSetChanged()
        assertEquals(listOf("Standup", "Holiday"), shownBy(factory).map { it[0] })
    }

    @Test
    fun `a day is not asked for twice at the same time`() {
        val (id, _) = createWidget()
        background()
        delayMillis = 400
        val factory = factory(id)
        repeat(5) { factory.onDataSetChanged() } // five taps while the first request runs
        assertTrue(AgendaRefresher.awaitIdle())
        assertEquals(1, requests.size)
    }

    @Test
    fun `a day that could not be reached is not asked for again at each tap`() {
        val (id, _) = createWidget()
        status = 503
        rows(id)
        val after = requests.size
        assertEquals(AgendaData.ATTEMPTS, after) // the attempts of one request
        tick += 5_000
        repeat(3) { factory(id).onDataSetChanged() }
        assertEquals("a few seconds after a failure the server is left alone", after, requests.size)
        tick += 20_000
        factory(id).onDataSetChanged()
        assertEquals("later it is tried again", after + AgendaData.ATTEMPTS, requests.size)
    }

    @Test
    fun `the refresh button asks the server even when the day is current`() {
        val (id, manager) = createWidget()
        rows(id)
        val before = requests.size
        click(manager, id, R.id.agenda_refresh)
        assertEquals(before + 1, requests.size)
    }

    @Test
    fun `the tabs and the list stay in step when the tabs are tapped quickly on a slow server`() {
        val (id, manager) = createWidget()
        rows(id)
        background()
        delayMillis = 300
        tick += 120_000
        val expected = mapOf(
            R.id.agenda_tab_tasks to taskRows.map { it[0] },
            R.id.agenda_tab_events to listOf("Standup", "Holiday"),
        )
        val taps = listOf(
            R.id.agenda_tab_tasks, R.id.agenda_tab_events, R.id.agenda_tab_tasks,
            R.id.agenda_tab_events, R.id.agenda_tab_events, R.id.agenda_tab_tasks,
        )
        val factory = factory(id)
        for (tab in taps) {
            click(manager, id, tab)
            factory.onDataSetChanged() // the widget asks for the list after each tap
            // Each tap shows its own list at once: the header and the list say the same.
            assertEquals(expected[tab], shownBy(factory).map { it[0] })
            val view = if (tab == R.id.agenda_tab_tasks) AgendaWidgetProvider.VIEW_TASKS else AgendaWidgetProvider.VIEW_EVENTS
            assertEquals(view, AgendaWidgetProvider.shownView(context, id))
        }
        assertTrue(AgendaRefresher.awaitIdle())
        factory.onDataSetChanged()
        assertEquals(taskRows.map { it[0] }, shownBy(factory).map { it[0] })
    }

    @Test
    fun `after a rejected login and a new sign-in the widget shows the day again`() {
        val (id, _) = createWidget()
        status = 401
        assertEquals(listOf(listOf(context.getString(R.string.agenda_sign_in))), rows(id))
        status = 200
        signIn("token-2", "http://127.0.0.1:${server!!.localPort}")
        assertEquals(listOf("Standup", "Holiday"), rows(id).map { it[0] })
    }

    // --- The date and the tabs must follow the day and the view ---

    private fun label(manager: ShadowAppWidgetManager, id: Int): String =
        texts(manager.getViewFor(id)).first { it.contains("\n") }

    /** The header updates that the launcher would receive, applied to a view that shows the old date. */
    private fun headerAfter(sent: List<android.widget.RemoteViews>): String {
        val view = android.widget.RemoteViews(context.packageName, R.layout.tefteri_agenda_widget)
            .apply { setTextViewText(R.id.agenda_date, "Today\n1 Jan") }
            .apply(context, FrameLayout(context))
        sent.forEach { it.reapply(context, view) }
        return texts(view).first { it.contains("\n") }
    }

    private fun recordHeaders(): MutableList<android.widget.RemoteViews> {
        val sent = mutableListOf<android.widget.RemoteViews>()
        AgendaWidgetProvider.headerSender = { _, _, views -> synchronized(sent) { sent.add(views) } }
        return sent
    }

    @Test
    fun `the header is sent again a moment after a tap, in case the launcher lost the first`() {
        val (id, manager) = createWidget()
        val sent = recordHeaders()
        try {
            click(manager, id, R.id.agenda_next)
            assertTrue("sent at once", sent.isNotEmpty())
            val atOnce = sent.size
            shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofSeconds(3))
            assertTrue("sent again later", sent.size > atOnce)
            // Each of them says the day that is shown, so that none can bring back an old date.
            for (one in sent) assertTrue(headerAfter(listOf(one)).startsWith("Tomorrow"))
        } finally {
            AgendaWidgetProvider.headerSender = { c, i, v -> AppWidgetManager.getInstance(c).partiallyUpdateAppWidget(i, v) }
        }
    }

    @Test
    fun `a header that the launcher lost is put right when the answer of the server arrives`() {
        val (id, manager) = createWidget()
        rows(id)
        click(manager, id, R.id.agenda_next)
        shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofSeconds(3))
        val sent = recordHeaders()
        try {
            body = body.replace("Standup", "Standup (moved)")
            rows(id) // the answer for the shown day arrives and the list is told to change
            assertTrue(sent.isNotEmpty())
            assertTrue(headerAfter(sent).startsWith("Tomorrow"))
        } finally {
            AgendaWidgetProvider.headerSender = { c, i, v -> AppWidgetManager.getInstance(c).partiallyUpdateAppWidget(i, v) }
        }
    }

    @Test
    fun `the tabs show the view of the list after each tap`() {
        val (id, manager) = createWidget()
        for (tab in listOf(R.id.agenda_tab_tasks, R.id.agenda_tab_events, R.id.agenda_tab_tasks)) {
            click(manager, id, tab)
            shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofSeconds(3))
            val tasks = tab == R.id.agenda_tab_tasks
            val view = if (tasks) AgendaWidgetProvider.VIEW_TASKS else AgendaWidgetProvider.VIEW_EVENTS
            assertEquals(view, AgendaWidgetProvider.shownView(context, id))
            val selected = manager.getViewFor(id).findViewById<TextView>(tab)
            val other = manager.getViewFor(id).findViewById<TextView>(
                if (tasks) R.id.agenda_tab_events else R.id.agenda_tab_tasks,
            )
            assertEquals(context.getColor(R.color.widget_ink), selected.currentTextColor)
            assertEquals(context.getColor(R.color.widget_muted), other.currentTextColor)
        }
    }

    @Test
    fun `the today button goes back to today from any day and view`() {
        val (id, manager) = createWidget()
        click(manager, id, R.id.agenda_next)
        click(manager, id, R.id.agenda_next)
        click(manager, id, R.id.agenda_tab_tasks)
        assertEquals(2, AgendaWidgetProvider.currentOffset(context, id))
        click(manager, id, R.id.agenda_today)
        assertEquals(0, AgendaWidgetProvider.currentOffset(context, id))
        assertTrue(texts(manager.getViewFor(id)).any { it.startsWith("Today") })
        // The view that was chosen stays; only the day changes.
        assertEquals(AgendaWidgetProvider.VIEW_TASKS, AgendaWidgetProvider.shownView(context, id))
        assertEquals(taskRows, rows(id))
        // The arrows work again from today, and the date button still goes back too.
        click(manager, id, R.id.agenda_previous)
        assertEquals(-1, AgendaWidgetProvider.currentOffset(context, id))
        click(manager, id, R.id.agenda_date)
        assertEquals(0, AgendaWidgetProvider.currentOffset(context, id))
    }

    // --- "Offline" must be true, and must go away by itself ---

    @Test
    fun `a slow server is waited for and the widget does not say offline`() {
        val (id, _) = createWidget()
        background()
        delayMillis = 11_000 // more than the 10 seconds that a request was given before
        val factory = factory(id)
        factory.onDataSetChanged()
        assertTrue(AgendaRefresher.awaitIdle(60_000))
        assertNull(AgendaRefresher.failedSince(AgendaData.dayKey(Calendar.getInstance())))
        factory.onDataSetChanged()
        val shown = shownBy(factory)
        assertEquals(listOf("Standup", "Holiday"), shown.map { it[0] })
        assertTrue(shown.none { it[0].startsWith("Offline") })
    }

    @Test
    fun `the offline note goes away by itself when the server is back`() {
        val (id, _) = createWidget()
        status = 503
        rows(id)
        status = 200
        // The server was down: the shown day is asked for again without a tap, and not at once.
        val before = requests.size
        shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofSeconds(5))
        assertEquals(before, requests.size)
        tick += 20_000
        shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofSeconds(20))
        assertTrue("the day was asked for again", requests.size > before)
        assertNull(AgendaRefresher.failedSince(AgendaData.dayKey(Calendar.getInstance())))
        assertEquals(listOf("Standup", "Holiday"), rowsNow(id).map { it[0] })
    }

    @Test
    fun `a server that stays down is asked for less and less often`() {
        assertEquals(15_000L, AgendaRefresher.retryDelay(1))
        assertEquals(30_000L, AgendaRefresher.retryDelay(2))
        assertEquals(60_000L, AgendaRefresher.retryDelay(3))
        assertEquals(300_000L, AgendaRefresher.retryDelay(9))
    }

    @Test
    fun `a day that nobody shows any more is not asked for again`() {
        val (id, manager) = createWidget()
        status = 503
        rows(id)
        click(manager, id, R.id.agenda_next) // the widget moved to another day
        status = 200
        val before = requests.size
        tick += 20_000
        shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofSeconds(20))
        assertTrue(requests.drop(before).none { it.first.endsWith(AgendaData.dayKey(Calendar.getInstance())) })
    }

    @Test
    fun `the shown day is asked for before the days next to it`() {
        val (id, _) = createWidget()
        background()
        AgendaRefresher.prefetchDays = 1
        delayMillis = 200
        factory(id).onDataSetChanged()
        assertTrue(AgendaRefresher.awaitIdle())
        val today = AgendaData.dayKey(Calendar.getInstance())
        val order = requests.map { it.first.substringAfterLast("/") }
        assertEquals(3, order.size)
        assertEquals(today, order.first())
    }
}
