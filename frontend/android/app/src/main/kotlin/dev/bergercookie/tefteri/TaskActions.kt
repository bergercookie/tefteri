package dev.bergercookie.tefteri

import android.content.Context
import java.net.HttpURLConnection
import java.net.URL

/** What a button of a task notification does to the task. */
enum class TaskOp(val key: String, val method: String, val path: String, val doneText: Int) {
    /** Marks the task as done. */
    COMPLETE("complete", "POST", "/tasks/%s/complete", R.string.reminder_done_complete),

    /** Removes the due date and the time. */
    NO_DATE("nodate", "DELETE", "/tasks/%s/schedule", R.string.reminder_done_no_date),

    /** Moves the task to tomorrow, at the same time of day. */
    TOMORROW("tomorrow", "POST", "/tasks/%s/tomorrow", R.string.reminder_done_tomorrow),
    ;

    companion object {
        fun of(key: String?): TaskOp? = values().firstOrNull { it.key == key }
    }
}

/** How a button press went. */
sealed class TaskOutcome {
    /** The server did it, or the task is gone already, so there is nothing left to do. */
    object Done : TaskOutcome()

    /** The login is not valid any more. */
    object SignIn : TaskOutcome()

    /** The task has no due date to move. */
    object NoDueDate : TaskOutcome()

    /** The server could not be reached, or refused. */
    object Failed : TaskOutcome()
}

/** Calls the server for a button of a task notification, with the login that the app saved. */
object TaskActions {
    private const val PREFS = "FlutterSharedPreferences"

    private fun taskIsGone(conn: HttpURLConnection): Boolean =
        try {
            val body = conn.errorStream?.bufferedReader()?.use { it.readText() } ?: ""
            body.contains("\"not_found\"") || body.contains("\"remote_gone\"")
        } catch (e: Exception) {
            false
        }

    /** Blocks while it asks the server. Call it off the main thread. */
    fun run(context: Context, taskId: String, op: TaskOp): TaskOutcome {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val token = prefs.getString("flutter.session_token", null)
        val server = prefs.getString("flutter.server_address", null)
        if (token.isNullOrEmpty() || server.isNullOrEmpty()) return TaskOutcome.SignIn
        return try {
            val url = URL("${server.trimEnd('/')}/api/v1" + op.path.format(android.net.Uri.encode(taskId)))
            val conn = url.openConnection() as HttpURLConnection
            try {
                conn.connectTimeout = 10_000
                conn.readTimeout = 10_000
                conn.requestMethod = op.method
                conn.setRequestProperty("Authorization", "Bearer $token")
                conn.setRequestProperty("X-Tefteri-Client", "tefteri")
                conn.setRequestProperty("Accept", "application/json")
                if (op.method == "POST") {
                    // A POST with no body still says that it has none.
                    conn.doOutput = true
                    conn.setFixedLengthStreamingMode(0)
                    conn.outputStream.close()
                }
                when (conn.responseCode) {
                    in 200..299 -> TaskOutcome.Done
                    401 -> TaskOutcome.SignIn
                    // A task that was deleted in the meantime says so with a code, and the
                    // notification is out of date. A 404 without the code is a server that does
                    // not know the route (an old one): that is a failure, not a success.
                    404 -> if (taskIsGone(conn)) TaskOutcome.Done else TaskOutcome.Failed
                    422 -> TaskOutcome.NoDueDate
                    else -> TaskOutcome.Failed
                }
            } finally {
                conn.disconnect()
            }
        } catch (e: Exception) {
            TaskOutcome.Failed
        }
    }
}
