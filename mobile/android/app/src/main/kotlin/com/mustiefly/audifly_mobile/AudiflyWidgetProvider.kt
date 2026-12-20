package com.mustiefly.audifly_mobile

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews

class AudiflyWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (widgetId in appWidgetIds) {
            updateSingleWidget(context, appWidgetManager, widgetId)
        }
    }

    companion object {
        const val PREFS_NAME = "audifly_widget_prefs"
        const val EXTRA_WIDGET_ACTION = "audifly_widget_action"

        fun updateAllWidgets(
            context: Context,
            title: String,
            artist: String,
            playing: Boolean
        ) {
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE).edit()
                .putString("title", title)
                .putString("artist", artist)
                .putBoolean("playing", playing)
                .apply()

            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(
                ComponentName(context, AudiflyWidgetProvider::class.java)
            )
            for (id in ids) {
                updateSingleWidget(context, manager, id)
            }
        }

        private fun updateSingleWidget(
            context: Context,
            manager: AppWidgetManager,
            widgetId: Int
        ) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val title = prefs.getString("title", "Audifly") ?: "Audifly"
            val artist = prefs.getString("artist", "Müzik Özgürlüktür") ?: "Müzik Özgürlüktür"
            val playing = prefs.getBoolean("playing", false)

            val views = RemoteViews(context.packageName, R.layout.audifly_widget)
            views.setTextViewText(R.id.widget_title, title)
            views.setTextViewText(R.id.widget_artist, artist)
            views.setTextViewText(R.id.widget_toggle, if (playing) "⏸" else "▶")

            views.setOnClickPendingIntent(R.id.widget_root, launchPendingIntent(context, null, 10))
            views.setOnClickPendingIntent(R.id.widget_prev, launchPendingIntent(context, "prev", 11))
            views.setOnClickPendingIntent(R.id.widget_toggle, launchPendingIntent(context, "toggle", 12))
            views.setOnClickPendingIntent(R.id.widget_next, launchPendingIntent(context, "next", 13))

            manager.updateAppWidget(widgetId, views)
        }

        private fun launchPendingIntent(
            context: Context,
            action: String?,
            reqCode: Int
        ): PendingIntent {
            val intent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                if (action != null) {
                    putExtra(EXTRA_WIDGET_ACTION, action)
                }
            }
            return PendingIntent.getActivity(
                context,
                reqCode,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        }
    }
}
