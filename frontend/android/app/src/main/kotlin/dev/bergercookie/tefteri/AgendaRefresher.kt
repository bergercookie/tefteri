package dev.bergercookie.tefteri

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import java.util.Calendar
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executor
import java.util.concurrent.Executors

/**
 * Asks the server for the days of the agenda widget in the background.
 *
 * The list of the widget must never wait for the network: Android calls the list on one lock, and
 * a request that takes seconds (or half a minute, when the network is bad) holds that lock, so no
 * tap of an arrow or of a tab can show anything until the request ends. The list shows the answer
 * that the phone kept ([AgendaData.kept]) at once, and this object brings it up to date in the
 * background and then tells the list to show the new answer.
 *
 * - A day that was asked for less than [FRESH_MILLIS] ago is not asked for again, so a switch
 *   between the events and the tasks, which show the same day, makes no request.
 * - The days before and after the shown one are loaded ahead ([prefetchDays]), so that an arrow
 *   finds its day ready.
 * - A day that is already being asked for is not asked for twice.
 * - A day that could not be reached is tried again after [RETRY_AFTER_MILLIS], not at each tap.
 */
object AgendaRefresher {
    /** An answer that is younger than this is current: no request is made. */
    const val FRESH_MILLIS = 60_000L

    /** A day that could not be reached is tried again at the earliest after this long. */
    const val RETRY_AFTER_MILLIS = 15_000L

    /** A small pool of threads for the requests. They do not keep the process alive. */
    fun threads(): Executor = Executors.newFixedThreadPool(3) { Thread(it, "tefteri-agenda").apply { isDaemon = true } }

    /** Where the requests run. A test replaces it with one that runs the work at once. */
    @Volatile
    var executor: Executor = threads()

    /** How many days on each side of the shown day are loaded ahead. A test sets it to 0. */
    @Volatile
    var prefetchDays = 1

    /** The time. A test sets it. */
    @Volatile
    var clock: () -> Long = System::currentTimeMillis

    private val lock = Object()
    private val inflight = HashSet<String>()
    private var pending = 0

    /** The days whose last attempt failed, with the time of that attempt. */
    private val failed = ConcurrentHashMap<String, Long>()

    @Volatile
    private var rejected = false

    /** The time of the last failed attempt for [key], or null when the last attempt worked. */
    fun failedSince(key: String): Long? = failed[key]

    /** True when the server did not accept the login: the list asks the person to sign in. */
    fun isRejected(): Boolean = rejected

    /** Forgets what was learned about the server: after a sign-out, or in a test. */
    fun reset() {
        failed.clear()
        rejected = false
        synchronized(lock) { inflight.clear(); pending = 0 }
    }

    /**
     * Brings the day [key] up to date in the background, unless it is current already. [force]
     * asks even when it is (the refresh button). The days next to it are loaded ahead.
     */
    fun request(context: Context, key: String, force: Boolean = false) {
        val app = context.applicationContext
        if (force || !isCurrent(app, key)) enqueue(app, key)
        for (step in 1..prefetchDays) {
            for (side in listOf(step, -step)) {
                val neighbour = shift(key, side)
                if (!isCurrent(app, neighbour)) enqueue(app, neighbour)
            }
        }
    }

    private fun isCurrent(app: Context, key: String): Boolean {
        val now = clock()
        val failedAt = failed[key]
        if (failedAt != null) return now - failedAt < RETRY_AFTER_MILLIS
        val kept = AgendaData.kept(app, key) ?: return false
        return now - kept.at < FRESH_MILLIS
    }

    private fun enqueue(app: Context, key: String) {
        synchronized(lock) {
            if (!inflight.add(key)) return
            pending++
        }
        executor.execute {
            try {
                work(app, key)
            } finally {
                synchronized(lock) {
                    inflight.remove(key)
                    pending--
                    lock.notifyAll()
                }
            }
        }
    }

    private fun work(app: Context, key: String) {
        val hadAnswer = AgendaData.kept(app, key) != null
        when (val outcome = AgendaData.refresh(app, key, clock)) {
            is AgendaData.RefreshOutcome.Updated -> {
                val recovered = failed.remove(key) != null
                val wasRejected = rejected
                rejected = false
                // The list is told only when it has something new to show.
                if (outcome.changed || !hadAnswer || recovered || wasRejected) notifyList(app, key)
            }
            AgendaData.RefreshOutcome.SignedOut -> {
                rejected = true
                notifyList(app, null)
            }
            AgendaData.RefreshOutcome.Unreachable -> {
                val before = failed.put(key, clock())
                // A server that fails says nothing about the login: do not keep asking to sign in.
                val wasRejected = rejected
                rejected = false
                if (before == null || wasRejected) notifyList(app, null)
            }
        }
    }

    /** Tells the lists that show the day [key] (all lists when it is null) to read their rows again. */
    private fun notifyList(app: Context, key: String?) {
        val manager = AppWidgetManager.getInstance(app)
        for (id in manager.getAppWidgetIds(ComponentName(app, AgendaWidgetProvider::class.java))) {
            if (key == null || AgendaData.dayKey(AgendaWidgetProvider.shownDay(app, id)) == key) {
                manager.notifyAppWidgetViewDataChanged(id, R.id.agenda_list)
                // The list changed, so the header is sent too: a header that a launcher lost
                // is then put right by the next answer of the server.
                AgendaWidgetProvider.pushHeader(app, id)
            }
        }
    }

    /** The day [key] moved by [days] days. */
    fun shift(key: String, days: Int): String {
        val parts = key.split("-")
        val cal = Calendar.getInstance().apply {
            clear()
            set(parts[0].toInt(), parts[1].toInt() - 1, parts[2].toInt(), 12, 0, 0)
            add(Calendar.DAY_OF_YEAR, days)
        }
        return AgendaData.dayKey(cal)
    }

    /** Waits until no request is running or waiting. For a test that uses a thread. */
    fun awaitIdle(timeoutMillis: Long = 10_000): Boolean {
        val end = System.currentTimeMillis() + timeoutMillis
        synchronized(lock) {
            while (pending > 0) {
                val left = end - System.currentTimeMillis()
                if (left <= 0) return false
                lock.wait(left)
            }
        }
        return true
    }
}
