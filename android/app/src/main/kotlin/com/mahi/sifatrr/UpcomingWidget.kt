package com.mahi.sifatrr

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.view.View
import android.widget.RemoteViews
import java.io.File
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale
import org.json.JSONArray

/** Coming releases on the home screen, from the list the app last saved. */
class UpcomingWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        for (id in ids) draw(context, manager, id)
    }

    override fun onAppWidgetOptionsChanged(
        context: Context, manager: AppWidgetManager, id: Int, options: Bundle
    ) = draw(context, manager, id)

    private fun draw(context: Context, manager: AppWidgetManager, id: Int) {
        val views = RemoteViews(context.packageName, R.layout.widget_upcoming)
        val open = PendingIntent.getActivity(
            context, 0,
            Intent(context, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        views.setOnClickPendingIntent(R.id.widget, open)

        // As many rows as fit the size the widget was given.
        val height = manager.getAppWidgetOptions(id)
            .getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 180)
        val rows = ((height - 44) / 38).coerceIn(1, 12)
        views.removeAllViews(R.id.rows)
        val releases = upcoming(context).take(rows)
        for ((day, title, detail) in releases) {
            val row = RemoteViews(context.packageName, R.layout.widget_row)
            row.setTextViewText(R.id.day, day)
            row.setTextViewText(R.id.title, title)
            row.setTextViewText(R.id.detail, detail)
            views.addView(R.id.rows, row)
        }
        views.setViewVisibility(R.id.empty, if (releases.isEmpty()) View.VISIBLE else View.GONE)
        manager.updateAppWidget(id, views)
    }

    /** Day, title and detail of everything from today on. */
    private fun upcoming(context: Context): List<Triple<String, String, String>> = try {
        val saved = JSONArray(File(context.filesDir, "upcoming.json").readText())
        val dates = SimpleDateFormat("yyyy-MM-dd", Locale.US)
        val today = dates.format(Calendar.getInstance().time)
        val tomorrow = dates.format(Calendar.getInstance().apply { add(Calendar.DATE, 1) }.time)
        val name = SimpleDateFormat("EEE d MMM", Locale.getDefault())
        (0 until saved.length()).map(saved::getJSONObject)
            .filter { it.getString("day") >= today }
            .map {
                val day = it.getString("day")
                Triple(
                    when (day) {
                        today -> "Today"
                        tomorrow -> "Tomorrow"
                        else -> name.format(dates.parse(day)!!)
                    },
                    it.getString("title"),
                    it.getString("detail") +
                        if (it.getBoolean("downloaded")) " • Downloaded" else "")
            }
    } catch (_: Exception) {
        // Nothing saved yet.
        emptyList()
    }

    companion object {
        fun refresh(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(ComponentName(context, UpcomingWidget::class.java))
            UpcomingWidget().onUpdate(context, manager, ids)
        }
    }
}
