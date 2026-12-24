package dev.bergercookie.tefteri

import android.content.Context
import android.util.Log
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/** One row of the agenda: an event or a task of a day. */
data class AgendaItem(
    val isTask: Boolean,
    val title: String,
    /** "09:00 - 10:30", "All day" or "" for a task without a time. */
    val time: String,
    /** The calendar or project, may be empty. */
    val detail: String,
    /** The color of the calendar or project as ARGB, or 0 for the accent. */
    val color: Int,
    val done: Boolean,
    /** An event that is over: it ended before now. The widget shows it grayed out. */
    val past: Boolean = false,
    /** The id of the task or the event in tefteri. A tap on the row opens it in the app. */
    val id: String = "",
    /** When an event ends, in milliseconds since 1970. */
    val endsAt: Long? = null,
)

/** What an answer of the server holds. */
sealed class AgendaResult {
    data class Loaded(val items: List<AgendaItem>) : AgendaResult()
    object Failed : AgendaResult()
}

/** Reads the day of the app from the server, with the token and address that the app saved. */
object AgendaData {
    private const val PREFS = "FlutterSharedPreferences"

    fun dayKey(cal: Calendar): String =
        String.format(
            Locale.ROOT, "%04d-%02d-%02d",
            cal.get(Calendar.YEAR), cal.get(Calendar.MONTH) + 1, cal.get(Calendar.DAY_OF_MONTH),
        )

    private const val CACHE = "tefteri_agenda_cache"
    private const val KEEP_MILLIS = 14L * 24 * 60 * 60 * 1000

    private const val TAG = "TefteriAgenda"

    /** How long the server may take to answer: a day that gathers several apps can be slow. */
    const val READ_TIMEOUT_MILLIS = 30_000
    const val CONNECT_TIMEOUT_MILLIS = 10_000

    /** How many times one run of the sync asks before it leaves the day to the next run. */
    const val ATTEMPTS = 2

    /** The wait between two attempts. A test sets it to 0. */
    @Volatile
    var retryDelayMillis = 2_000L

    private sealed class Answer {
        data class Body(val text: String) : Answer()
        object Unauthorized : Answer()
        object Failure : Answer()
    }

    private fun ask(server: String, token: String, key: String): Answer =
        try {
            val url = URL("${server.trimEnd('/')}/api/v1/views/day/$key")
            val conn = url.openConnection() as HttpURLConnection
            try {
                conn.connectTimeout = CONNECT_TIMEOUT_MILLIS
                conn.readTimeout = READ_TIMEOUT_MILLIS
                conn.setRequestProperty("Authorization", "Bearer $token")
                conn.setRequestProperty("X-Tefteri-Client", "tefteri")
                conn.setRequestProperty("Accept", "application/json")
                when (conn.responseCode) {
                    200 -> Answer.Body(conn.inputStream.bufferedReader().use { it.readText() })
                    401 -> Answer.Unauthorized
                    else -> {
                        Log.w(TAG, "the server answered ${conn.responseCode} for $key")
                        Answer.Failure
                    }
                }
            } finally {
                conn.disconnect()
            }
        } catch (e: Exception) {
            Log.w(TAG, "no answer for $key: $e")
            Answer.Failure
        }

    /** What the server was last asked for a day, and when. */
    data class Kept(val body: String, val at: Long)

    /** How a request to the server for a day ended. */
    enum class Outcome {
        /** The server answered and the answer is kept. */
        UPDATED,

        /** No login, or the server did not accept it. The kept answers are forgotten. */
        SIGNED_OUT,

        /** Every attempt failed (the network, the server). The kept answer, if any, stays. */
        UNREACHABLE,
    }

    private fun login(context: Context): Pair<String, String>? {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val token = prefs.getString("flutter.session_token", null)
        val server = prefs.getString("flutter.server_address", null)
        return if (token.isNullOrEmpty() || server.isNullOrEmpty()) null else token to server
    }

    /** What tells one login from another. The token itself is not copied. */
    private fun owner(login: Pair<String, String>): String = "${login.second} ${login.first.hashCode()}"

    /**
     * True when the app saved a login that the server did not refuse. No request is made. Kept
     * answers that belong to another login (a sign-out, another account) are forgotten here.
     */
    fun signedIn(context: Context): Boolean {
        val login = login(context)
        val current = login?.let { owner(it) }
        val cache = cache(context)
        val kept = cache.getString("owner", null)
        if (kept != current) {
            val edit = cache.edit().clear()
            if (current != null) edit.putString("owner", current)
            edit.commit()
        }
        return current != null && cache.getString("rejected", null) != current
    }

    /** Lets the server be asked again after it refused the login (the refresh button). */
    fun forgetRejection(context: Context) {
        cache(context).edit().remove("rejected").commit()
    }

    /** The last answer for [key], read from the phone. It never asks the server. */
    fun kept(context: Context, key: String): Kept? {
        val body = cache(context).getString("body_$key", null) ?: return null
        return Kept(body, cache(context).getLong("at_$key", 0L))
    }

    /** The rows of the kept answer for [key], or null when there is none that can be read. */
    fun keptRows(context: Context, key: String, now: Long = System.currentTimeMillis()): AgendaResult.Loaded? {
        val kept = kept(context, key) ?: return null
        return parse(kept.body, now) as? AgendaResult.Loaded
    }

    /** True when the last request for [key] failed, and no answer came after it. */
    fun failed(context: Context, key: String): Boolean = cache(context).contains("failed_$key")

    /**
     * Asks the server for the day [key] and keeps the answer, or the fact that it did not come.
     * This blocks. Only [AgendaSync] calls it, from a job: Android gives a job the network also
     * when the app is not running.
     */
    fun refresh(context: Context, key: String, now: () -> Long = System::currentTimeMillis): Outcome {
        if (!signedIn(context)) return Outcome.SIGNED_OUT
        val login = login(context) ?: return Outcome.SIGNED_OUT
        for (attempt in 1..ATTEMPTS) {
            when (val answer = ask(login.second, login.first, key)) {
                is Answer.Body -> {
                    // Only an answer that can be read is kept.
                    if (parse(answer.text, now()) !is AgendaResult.Loaded) break
                    remember(context, key, answer.text, now())
                    return Outcome.UPDATED
                }
                Answer.Unauthorized -> {
                    cache(context).edit().clear()
                        .putString("owner", owner(login)).putString("rejected", owner(login)).commit()
                    return Outcome.SIGNED_OUT
                }
                Answer.Failure -> if (attempt < ATTEMPTS && retryDelayMillis > 0) Thread.sleep(retryDelayMillis)
            }
        }
        cache(context).edit().putBoolean("failed_$key", true).commit()
        return Outcome.UNREACHABLE
    }

    private fun cache(context: Context) = context.getSharedPreferences(CACHE, Context.MODE_PRIVATE)

    private fun remember(context: Context, key: String, body: String, at: Long) {
        val edit = cache(context).edit().putString("body_$key", body).putLong("at_$key", at).remove("failed_$key")
        // Forget the days that are old: the cache holds a few days, not a history.
        for ((name, value) in cache(context).all) {
            if (name.startsWith("at_") && value is Long && at - value > KEEP_MILLIS) {
                edit.remove(name).remove("body_" + name.removePrefix("at_"))
            }
        }
        edit.commit()
    }

    /** Forgets every kept answer. */
    fun clearCache(context: Context) {
        cache(context).edit().clear().commit()
    }

    /** Turns the body of `GET /views/day/{day}` into rows: events by start, then tasks. */
    fun parse(body: String, now: Long = System.currentTimeMillis()): AgendaResult {
        return try {
            val root = JSONObject(body)
            val items = mutableListOf<AgendaItem>()
            val entries = root.optJSONArray("entries")
            for (i in 0 until (entries?.length() ?: 0)) {
                val e = entries!!.getJSONObject(i)
                val allDay = e.optBoolean("all_day")
                items.add(
                    AgendaItem(
                        id = e.optString("id"),
                        isTask = false,
                        title = e.optString("title"),
                        time = if (allDay) "All day"
                        else "${clock(e.optString("start"))} - ${clock(e.optString("end"))}",
                        detail = e.optString("location"),
                        color = color(e.optString("color")),
                        done = false,
                        // An all-day event ends at the end of its day, so it is over on the next day.
                        past = isOver(e.optString("end"), now),
                        endsAt = dueMillis(e.optString("end")),
                    ),
                )
            }
            // The events that are over come first, even before an all-day event of today, so that
            // an earlier event that the person brings back is above the next one.
            items.sortByDescending { it.past }
            val tasks = root.optJSONArray("tasks")
            // The tasks go in the order of their due time, the earliest first, and a task that is
            // done stays in its place (it is grayed out). Tasks that are due at the same time go
            // by title. The server sorts them too; sorting here keeps the order when the list is
            // an old one from the cache.
            val dated = mutableListOf<Pair<Long?, AgendaItem>>()
            for (i in 0 until (tasks?.length() ?: 0)) {
                val t = tasks!!.getJSONObject(i)
                val due = if (t.isNull("due_at")) null else t.optString("due_at")
                dated.add(
                    dueMillis(due) to AgendaItem(
                        id = t.optString("id"),
                        isTask = true,
                        title = t.optString("title"),
                        time = if (t.optBoolean("all_day") || due == null) ""
                        else "Due ${clock(due)}",
                        detail = if (t.isNull("project")) "" else t.optString("project"),
                        color = color(if (t.isNull("project_color")) "" else t.optString("project_color")),
                        done = t.optString("status") == "done",
                    ),
                )
            }
            items.addAll(
                dated.sortedWith(
                    compareBy<Pair<Long?, AgendaItem>>({ it.first == null }, { it.first ?: 0L })
                        .thenBy { it.second.title.lowercase(Locale.ROOT) },
                ).map { it.second },
            )
            AgendaResult.Loaded(items)
        } catch (e: Exception) {
            AgendaResult.Failed
        }
    }

    /** The moment of a due time such as `2026-11-22T09:00:00Z`, or null when there is none. */
    fun dueMillis(iso: String?): Long? =
        try {
            if (iso == null || iso.length < 19) null else millis(iso)
        } catch (e: Exception) {
            null
        }

    /** The time of [endIso] is not after [now]. An end that cannot be read is not over. */
    fun isOver(endIso: String, now: Long): Boolean =
        try {
            if (endIso.length < 19) false else millis(endIso) <= now
        } catch (e: Exception) {
            false
        }

    /** `2030-03-10T14:15:00Z` as milliseconds since 1970. */
    private fun millis(iso: String): Long {
        val parser = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss", Locale.ROOT)
        parser.timeZone = TimeZone.getTimeZone("UTC")
        return parser.parse(iso.substring(0, 19))!!.time
    }

    /** "#rrggbb" to ARGB, or 0. */
    fun color(hex: String): Int {
        if (!Regex("#[0-9a-fA-F]{6}").matches(hex)) return 0
        return (0xFF000000L or hex.substring(1).toLong(16)).toInt()
    }

    /** The local "HH:mm" of a time such as `2026-11-22T09:00:00Z` (UTC). */
    fun clock(iso: String): String {
        if (iso.length < 19) return ""
        return try {
            val parser = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss", Locale.ROOT)
            parser.timeZone = TimeZone.getTimeZone("UTC")
            val moment: Date = parser.parse(iso.substring(0, 19)) ?: return ""
            SimpleDateFormat("HH:mm", Locale.ROOT).format(moment)
        } catch (e: Exception) {
            ""
        }
    }
}
