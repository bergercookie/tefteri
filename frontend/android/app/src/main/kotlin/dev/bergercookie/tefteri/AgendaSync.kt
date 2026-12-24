package dev.bergercookie.tefteri

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.util.Log
import kotlin.concurrent.thread

/**
 * Brings the days of the agenda widgets up to date, in a job.
 *
 * A job is the way to use the network when the app is not on the screen. A thread that a tap or
 * the widget starts by itself is not enough: after the phone removed the app from memory, Android
 * freezes such a process, or (Android 15) refuses its requests, and the widget said "Offline"
 * until the app was opened again.
 *
 * There is one job. It reads what the widgets show when it runs, so a tap while it runs needs no
 * second job: the running one looks again. A day that could not be reached is tried again by
 * JobScheduler, later each time, and only when the phone has a network.
 */
object AgendaSync {
    const val JOB_ID = 7_301

    /** An answer that is younger than this is current: no request is made. */
    const val FRESH_MILLIS = 60_000L

    private const val BACKOFF_MILLIS = 30_000L
    private const val TAG = "TefteriAgenda"

    private val lock = Any()
    private var running = false
    private var again = false

    /** Asks for a run of the job, soon. */
    fun request(context: Context) {
        synchronized(lock) {
            if (running) {
                again = true
                return
            }
        }
        if (AgendaState.ids(context).isEmpty()) return
        val scheduler = context.getSystemService(JobScheduler::class.java)
        // A tap waits for the answer, so the job is expedited where Android has that. It has a
        // quota; when that is used up, an ordinary job does the work a bit later.
        val expedited = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            scheduler.schedule(job(context, expedited = true)) == JobScheduler.RESULT_SUCCESS
        if (!expedited) scheduler.schedule(job(context, expedited = false))
    }

    private fun job(context: Context, expedited: Boolean): JobInfo {
        val builder = JobInfo.Builder(JOB_ID, ComponentName(context, AgendaSyncService::class.java))
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
            .setBackoffCriteria(BACKOFF_MILLIS, JobInfo.BACKOFF_POLICY_EXPONENTIAL)
        if (expedited && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) builder.setExpedited(true)
        return builder.build()
    }

    fun cancel(context: Context) {
        context.getSystemService(JobScheduler::class.java).cancel(JOB_ID)
    }

    /** The days to have, the ones on the screen first, then the ones an arrow leads to. */
    fun wantedDays(context: Context): List<String> {
        val shown = AgendaState.ids(context).map { AgendaData.dayKey(AgendaState.shownDay(context, it)) }
        val near = shown.flatMap { listOf(AgendaState.shift(it, 1), AgendaState.shift(it, -1)) }
        return (shown + near).distinct()
    }

    private fun isStale(context: Context, key: String): Boolean {
        val kept = AgendaData.kept(context, key) ?: return true
        return AgendaState.clock() - kept.at >= FRESH_MILLIS || kept.at < AgendaState.forcedAt(context)
    }

    /**
     * Loads every wanted day that is not current and redraws the widgets as the answers come.
     * Blocks. Returns false when a day on a widget could not be reached, so that the job runs
     * again later.
     */
    fun run(context: Context): Boolean {
        synchronized(lock) {
            running = true
            again = false
        }
        var reached = true
        try {
            do {
                reached = pass(context)
            } while (synchronized(lock) { again.also { again = false } })
        } finally {
            synchronized(lock) { running = false }
        }
        return reached
    }

    private fun pass(context: Context): Boolean {
        val tried = HashSet<String>()
        while (true) {
            if (!AgendaData.signedIn(context)) break
            // Read again each time: a tap may have changed the day while the last request ran.
            val key = wantedDays(context).firstOrNull { it !in tried && isStale(context, it) } ?: break
            tried.add(key)
            val outcome = AgendaData.refresh(context, key, AgendaState.clock)
            Log.i(TAG, "sync of $key: $outcome")
            val onScreen = AgendaState.ids(context).any { AgendaData.dayKey(AgendaState.shownDay(context, it)) == key }
            if (onScreen || outcome == AgendaData.Outcome.SIGNED_OUT) AgendaRender.drawAll(context)
            if (outcome == AgendaData.Outcome.UNREACHABLE) return !onScreen
            if (outcome == AgendaData.Outcome.SIGNED_OUT) break
        }
        // A widget that shows a message (sign in, no network) is put right.
        AgendaRender.drawAll(context)
        return true
    }
}

/** Runs [AgendaSync] when JobScheduler says so. */
class AgendaSyncService : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        val app = applicationContext
        thread(name = "tefteri-agenda") {
            val reached = AgendaSync.run(app)
            jobFinished(params, !reached)
        }
        return true
    }

    /** Android stopped the job (the network went away, for example): run it again later. */
    override fun onStopJob(params: JobParameters): Boolean = true
}
