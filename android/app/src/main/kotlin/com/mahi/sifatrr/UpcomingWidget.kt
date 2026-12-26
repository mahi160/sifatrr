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
import org.json.JSONObject

/** Coming releases on the home screen, from the list the app last saved. */
class UpcomingWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        for (id in ids) draw(context, manager, id)
    }

    override fun onAppWidgetOptionsChanged(
        context: Context, manager: AppWidgetManager, id: Int, options: Bundle
    ) = draw(context, manager, id)

    private fun draw(context: Context, manager: AppWidgetManager, id: Int) {
        val options = manager.getAppWidgetOptions(id)
        fun height(key: String) = options.getInt(key, 180).takeIf { it > 0 } ?: 180
        val saved = saved(context)
        // Sideways a widget is its least height, upright its most.
        manager.updateAppWidget(
            id,
            RemoteViews(
                views(context, saved, height(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT)),
                views(context, saved, height(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT))))
    }

    private fun views(context: Context, saved: Saved?, height: Int): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.widget_upcoming)
        val open = PendingIntent.getActivity(
            context, 0,
            Intent(context, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        views.setOnClickPendingIntent(R.id.widget, open)

        // As many rows as fit, larger text taking more room.
        val scale = context.resources.configuration.fontScale
        val rows = ((height - 32 - 18 * scale) / (4 + 34 * scale)).toInt().coerceIn(1, 12)
        views.removeAllViews(R.id.rows)
        val releases = saved?.releases.orEmpty().take(rows)
        for ((day, title, detail) in releases) {
            val row = RemoteViews(context.packageName, R.layout.widget_row)
            row.setTextViewText(R.id.day, day)
            row.setTextViewText(R.id.title, title)
            row.setTextViewText(R.id.detail, detail)
            views.addView(R.id.rows, row)
        }
        views.setTextViewText(R.id.header, listOfNotNull("Coming up", saved?.note).joinToString(" • "))
        views.setTextViewText(
            R.id.empty,
            when {
                saved == null -> "Open Trakrr to fill this."
                saved.partial -> "Some releases could not be loaded."
                else -> "Nothing coming up."
            })
        views.setViewVisibility(R.id.empty, if (releases.isEmpty()) View.VISIBLE else View.GONE)
        return views
    }

    /**
     * Day, title and detail of everything from today on; [note] says how far the
     * list is to be trusted.
     */
    private class Saved(
        val releases: List<Triple<String, String, String>>,
        val partial: Boolean,
        val note: String?)

    private fun saved(context: Context): Saved? = try {
        val text = File(context.filesDir, "upcoming.json").readText()
        // 0.3.0 saved the list alone.
        val whole = if (text.startsWith("[")) null else JSONObject(text)
        val list = whole?.getJSONArray("releases") ?: JSONArray(text)
        val dates = SimpleDateFormat("yyyy-MM-dd", Locale.US)
        val today = dates.format(Calendar.getInstance().time)
        val tomorrow = dates.format(Calendar.getInstance().apply { add(Calendar.DATE, 1) }.time)
        val name = SimpleDateFormat("EEE d MMM", Locale.getDefault())
        val releases = (0 until list.length()).map(list::getJSONObject)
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
        val partial = whole?.optBoolean("partial") == true
        val synced = whole?.optString("synced").orEmpty().take(10)
        val note = listOfNotNull(
            if (synced.isEmpty() || synced == today) null
            else "as of " + name.format(dates.parse(synced)!!),
            if (partial) "incomplete" else null)
        Saved(releases, partial, note.joinToString(", ").ifEmpty { null })
    } catch (_: Exception) {
        // Nothing saved yet.
        null
    }

    companion object {
        fun refresh(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(ComponentName(context, UpcomingWidget::class.java))
            UpcomingWidget().onUpdate(context, manager, ids)
        }
    }
}
