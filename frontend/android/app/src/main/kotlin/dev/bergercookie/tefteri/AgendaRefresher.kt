package dev.bergercookie.tefteri

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.os.Handler
import android.os.Looper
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

    /** How many attempts in a row failed for a day: the wait before the next one grows with it. */
    private val misses = ConcurrentHashMap<String, Int>()

    /** Bumped by [reset], so that a retry that was planned before it does nothing. */
    @Volatile
    private var generation = 0

    /** The wait before attempt number [misses] + 1: 15 s, 30 s, 60 s, up to 5 minutes. */
    fun retryDelay(misses: Int): Long = (RETRY_AFTER_MILLIS shl (misses - 1).coerceIn(0, 5)).coerceAtMost(MAX_RETRY_MILLIS)

    private const val MAX_RETRY_MILLIS = 5 * 60_000L

    /** The time of the last failed attempt for [key], or null when the last attempt worked. */
    fun failedSince(key: String): Long? = failed[key]

    /** True when the server did not accept the login: the list asks the person to sign in. */
    fun isRejected(): Boolean = rejected

    /** Forgets what was learned about the server: after a sign-out, or in a test. */
    fun reset() {
        failed.clear()
        misses.clear()
        generation++
        rejected = false
        synchronized(lock) { inflight.clear(); pending = 0 }
    }

    /**
     * Brings the day [key] up to date in the background, unless it is current already. [force]
     * asks even when it is (the refresh button). The days next to it are loaded ahead.
     */
    fun request(context: Context, key: String, force: Boolean = false) {
        val app = context.applicationContext
        // The shown day goes first, alone. The days next to it follow when it is done, so that
        // they never slow the day that the person looks at (a server that gathers several apps
        // for a day answers three days at once much slower than one).
        if (force || !isCurrent(app, key)) enqueue(app, key) { prefetch(app, key) } else prefetch(app, key)
    }

    private fun prefetch(app: Context, key: String) {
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

    private fun enqueue(app: Context, key: String, then: (() -> Unit)? = null) {
        synchronized(lock) {
            if (!inflight.add(key)) return
            pending++
        }
        executor.execute {
            try {
                work(app, key)
                // Still counted as running while it queues the next work, so awaitIdle sees it.
                then?.invoke()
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
                misses.remove(key)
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
                val n = misses.merge(key, 1, Int::plus) ?: 1
                planRetry(app, key, n)
                // A server that fails says nothing about the login: do not keep asking to sign in.
                val wasRejected = rejected
                rejected = false
                if (before == null || wasRejected) notifyList(app, null)
            }
        }
    }

    /**
     * A failure is not left for the person to find: the day is asked for again, by itself, a
     * little later and then less often, for as long as a widget shows it. Without this, "Offline"
     * stayed on the widget after the network was back, until the next tap.
     */
    private fun planRetry(app: Context, key: String, misses: Int) {
        val planned = generation
        Handler(Looper.getMainLooper()).postDelayed({
            if (planned != generation) return@postDelayed
            if (shownAnywhere(app, key)) request(app, key)
        }, retryDelay(misses))
    }

    private fun shownAnywhere(app: Context, key: String): Boolean {
        val manager = AppWidgetManager.getInstance(app)
        return manager.getAppWidgetIds(ComponentName(app, AgendaWidgetProvider::class.java))
            .any { AgendaData.dayKey(AgendaWidgetProvider.shownDay(app, it)) == key }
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
