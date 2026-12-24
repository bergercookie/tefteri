package dev.bergercookie.tefteri

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import java.util.Calendar

/**
 * What each agenda widget shows: the day, the view (events or tasks) and whether the events that
 * are over are shown. All of it is on disk, because the process of the app can be gone at any
 * moment between two taps.
 */
object AgendaState {
    const val VIEW_EVENTS = "events"
    const val VIEW_TASKS = "tasks"

    private const val PREFS = "tefteri_agenda_widget"

    /** The time. A test sets it. */
    @Volatile
    var clock: () -> Long = System::currentTimeMillis

    private fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun ids(context: Context): IntArray =
        AppWidgetManager.getInstance(context)
            .getAppWidgetIds(ComponentName(context, AgendaWidgetProvider::class.java))

    fun today(): Calendar = Calendar.getInstance().apply { timeInMillis = clock() }

    /** The day that the widget shows: the one that the arrows chose today, else today. */
    fun shownDay(context: Context, id: Int): Calendar {
        val p = prefs(context)
        val today = today()
        val shown = p.getString("shown_$id", null)
        if (shown != null && p.getString("set_on_$id", null) == AgendaData.dayKey(today)) {
            parseDay(shown)?.let { return it }
        }
        return today
    }

    /**
     * Moves the widget by [step] days, or back to today when [step] is 0. The day is kept as the
     * day itself, not as a number of days from today, and it counts only on the day it was chosen.
     */
    fun move(context: Context, id: Int, step: Int) {
        val day = if (step == 0) today() else shownDay(context, id).apply { add(Calendar.DAY_OF_YEAR, step) }
        prefs(context).edit()
            .putString("shown_$id", AgendaData.dayKey(day))
            .putString("set_on_$id", AgendaData.dayKey(today()))
            .remove("earlier_$id")
            .commit()
    }

    fun view(context: Context, id: Int): String =
        if (prefs(context).getString("view_$id", VIEW_EVENTS) == VIEW_TASKS) VIEW_TASKS else VIEW_EVENTS

    fun setView(context: Context, id: Int, view: String) {
        prefs(context).edit().putString("view_$id", view).remove("earlier_$id").commit()
    }

    /** True when the events of the shown day that are over are listed too. */
    fun showsEarlier(context: Context, id: Int): Boolean =
        prefs(context).getString("earlier_$id", null) == AgendaData.dayKey(shownDay(context, id))

    fun toggleEarlier(context: Context, id: Int) {
        val edit = prefs(context).edit()
        if (showsEarlier(context, id)) edit.remove("earlier_$id")
        else edit.putString("earlier_$id", AgendaData.dayKey(shownDay(context, id)))
        edit.commit()
    }

    fun forget(context: Context, id: Int) {
        prefs(context).edit()
            .remove("shown_$id").remove("set_on_$id").remove("view_$id").remove("earlier_$id")
            .commit()
    }

    /** An answer that is older than this moment is asked for again (the refresh button). */
    fun forcedAt(context: Context): Long = prefs(context).getLong("forced_at", 0L)

    fun force(context: Context) {
        prefs(context).edit().putLong("forced_at", clock()).commit()
    }

    /** Days from today that the widget shows: 1 is tomorrow, -1 is yesterday. */
    fun offset(context: Context, id: Int): Int {
        fun noon(c: Calendar) = Calendar.getInstance().apply {
            clear()
            set(c.get(Calendar.YEAR), c.get(Calendar.MONTH), c.get(Calendar.DAY_OF_MONTH), 12, 0, 0)
        }.timeInMillis
        val days = (noon(shownDay(context, id)) - noon(today())) / (24.0 * 60 * 60 * 1000)
        return Math.round(days).toInt()
    }

    /** `2026-11-22` moved by [days] days. */
    fun shift(key: String, days: Int): String {
        val day = parseDay(key) ?: return key
        day.add(Calendar.DAY_OF_YEAR, days)
        return AgendaData.dayKey(day)
    }

    private fun parseDay(key: String): Calendar? {
        val parts = key.split("-").mapNotNull { it.toIntOrNull() }
        if (parts.size != 3) return null
        return Calendar.getInstance().apply {
            clear()
            set(parts[0], parts[1] - 1, parts[2], 12, 0, 0)
        }
    }
}
