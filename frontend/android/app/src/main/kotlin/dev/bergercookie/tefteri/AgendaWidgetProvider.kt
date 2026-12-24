package dev.bergercookie.tefteri

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.util.Log

/**
 * The agenda widget: the events and the tasks of one day, with arrows to the day before and the
 * day after. It shows today until the arrows are used, and goes back to today on the next day.
 *
 * Each tap does the same: change [AgendaState], draw from the phone ([AgendaRender]), and ask
 * [AgendaSync] to bring the data up to date. Nothing here waits for the network.
 */
class AgendaWidgetProvider : AppWidgetProvider() {

    /** After a restart of the phone, an update of the app, and every half hour. */
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        Log.i(TAG, "update of ${ids.toList()}")
        AgendaRender.drawAll(context)
        AgendaSync.request(context)
    }

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle?) {
        AgendaRender.draw(context, id)
    }

    override fun onDeleted(context: Context, ids: IntArray) {
        for (id in ids) AgendaState.forget(context, id)
    }

    override fun onDisabled(context: Context) {
        AgendaSync.cancel(context)
        AgendaRender.cancelTick(context)
    }

    override fun onReceive(context: Context, intent: Intent) {
        val id = widgetIdOf(intent)
        Log.i(TAG, "received ${intent.action} for widget $id")
        when (intent.action) {
            ACTION_PREVIOUS -> change(context, id) { AgendaState.move(context, id, -1) }
            ACTION_NEXT -> change(context, id) { AgendaState.move(context, id, 1) }
            ACTION_TODAY -> change(context, id) { AgendaState.move(context, id, 0) }
            ACTION_EVENTS -> change(context, id) { AgendaState.setView(context, id, AgendaState.VIEW_EVENTS) }
            ACTION_TASKS -> change(context, id) { AgendaState.setView(context, id, AgendaState.VIEW_TASKS) }
            ACTION_EARLIER -> change(context, id) { AgendaState.toggleEarlier(context, id) }
            ACTION_REFRESH -> change(context, id) {
                AgendaState.force(context)
                AgendaData.forgetRejection(context)
            }
            ACTION_TICK -> {
                AgendaRender.drawAll(context)
                AgendaSync.request(context)
            }
            else -> super.onReceive(context, intent)
        }
    }

    private fun change(context: Context, id: Int, state: () -> Unit) {
        if (id == AppWidgetManager.INVALID_APPWIDGET_ID) return
        state()
        AgendaRender.draw(context, id, toTop = true)
        AgendaSync.request(context)
    }

    companion object {
        const val ACTION_PREVIOUS = "dev.bergercookie.tefteri.agenda.PREVIOUS"
        const val ACTION_NEXT = "dev.bergercookie.tefteri.agenda.NEXT"
        const val ACTION_TODAY = "dev.bergercookie.tefteri.agenda.TODAY"
        const val ACTION_REFRESH = "dev.bergercookie.tefteri.agenda.REFRESH"
        const val ACTION_EVENTS = "dev.bergercookie.tefteri.agenda.EVENTS"
        const val ACTION_TASKS = "dev.bergercookie.tefteri.agenda.TASKS"
        const val ACTION_EARLIER = "dev.bergercookie.tefteri.agenda.EARLIER"
        const val ACTION_TICK = "dev.bergercookie.tefteri.agenda.TICK"

        private const val TAG = "TefteriAgenda"

        /**
         * The person leaves the app. They may have changed tasks or events in it, or signed out,
         * so the widgets are drawn again and their days are asked for.
         */
        fun appLeft(context: Context) {
            if (AgendaState.ids(context).isEmpty()) return
            AgendaState.force(context)
            AgendaRender.drawAll(context)
            AgendaSync.request(context)
        }

        /** The widget that an intent is for: its extra, or the address of the intent. */
        fun widgetIdOf(intent: Intent): Int {
            val id = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID)
            if (id != AppWidgetManager.INVALID_APPWIDGET_ID) return id
            val fromData = intent.data?.takeIf { it.scheme == "tefteri-agenda" }?.pathSegments?.firstOrNull()
            return fromData?.toIntOrNull() ?: AppWidgetManager.INVALID_APPWIDGET_ID
        }
    }
}
