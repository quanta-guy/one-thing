package com.vkant.habit_tracker

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.BitmapFactory
import android.widget.RemoteViews
import java.io.File

private fun tap(c: Context, code: Int, intent: Intent) = PendingIntent.getActivity(
    c, code, intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
)

/** The town, the next task and one button that starts a session. */
class WorldWidget : AppWidgetProvider() {
    override fun onUpdate(c: Context, m: AppWidgetManager, ids: IntArray) = refresh(c)

    companion object {
        fun ids(c: Context): IntArray =
            AppWidgetManager.getInstance(c).getAppWidgetIds(ComponentName(c, WorldWidget::class.java))

        fun refresh(c: Context) {
            val p = c.getSharedPreferences("widget", Context.MODE_PRIVATE)
            val day = c.getSharedPreferences("nudge", Context.MODE_PRIVATE)
            val pickDay = day.getLong("pickDay", -1)
            val expired = pickDay >= 0 && pickDay != troubleDay(System.currentTimeMillis())
            val task = if (expired) "Suggested for now" else day.getString("task", null) ?: p.getString("task", null)
            val v = RemoteViews(c.packageName, R.layout.widget_world)
            BitmapFactory.decodeFile(File(c.filesDir, "widget.png").path)?.let { v.setImageViewBitmap(R.id.scene, it) }
            v.setTextViewText(R.id.task, if (day.getBoolean("hideTaskNames", false)) "Your robots are ready when you are."
                else task?.takeIf { it.isNotEmpty() }
                ?: if (day.contains("task")) "All done for today" else "Open One Thing once to set this up")
            v.setTextViewText(R.id.go, if (day.contains("task")) {
                if (!task.isNullOrEmpty()) "Go, ${day.getInt("minutes", 25)} min" else "Open"
            } else p.getString("button", "Open"))
            v.setOnClickPendingIntent(R.id.scene, tap(c, 1, Intent(c, MainActivity::class.java)))
            v.setOnClickPendingIntent(R.id.go, tap(c, 2, Intent(c, GoActivity::class.java)))
            AppWidgetManager.getInstance(c).updateAppWidget(ids(c), v)
        }
    }
}

/** One button: say a task. */
class MicWidget : AppWidgetProvider() {
    override fun onUpdate(c: Context, m: AppWidgetManager, ids: IntArray) {
        val v = RemoteViews(c.packageName, R.layout.widget_mic)
        v.setOnClickPendingIntent(R.id.mic, tap(c, 3, Intent(c, QuickAddActivity::class.java)))
        m.updateAppWidget(ids, v)
    }
}

/** A picture and one line, recomputed by Android even when Flutter has not run for days. */
class NudgeWidget : AppWidgetProvider() {
    override fun onUpdate(c: Context, m: AppWidgetManager, ids: IntArray) = refresh(c)

    companion object {
        fun refresh(c: Context) {
            val p = c.getSharedPreferences("nudge", Context.MODE_PRIVATE)
            val now = System.currentTimeMillis()
            val days = p.getString("workDays", "1,2,3,4,5,6")!!.split(',').mapNotNull { it.toIntOrNull() }.toSet()
            val window = nudgeWindow(now, p.getInt("startMinute", 510), p.getInt("endMinute", 1305), days)
            val until = p.getLong("focusUntil", 0)
            val restUntil = p.getLong("restUntil", 0)
            val pendingDay = p.getLong("troubleDay", -1).takeIf { it >= 0 }
            val active = p.getBoolean("focusActive", false)
            val mood = nudgeMood(now, p.getLong("lastActive", 0), window.start, window.end, window.isWorkDay, until, now / 1800000, restUntil, pendingDay, active)
            val v = RemoteViews(c.packageName, R.layout.widget_nudge)
            val picture = when (mood.mood) {
                "party" -> R.drawable.mood_party
                "calm" -> R.drawable.mood_calm
                "bored" -> R.drawable.mood_bored
                "judging" -> R.drawable.mood_judging
                "fire" -> R.drawable.mood_fire
                else -> R.drawable.mood_asleep
            }
            // Optional art may be absent, and APK resource paths may be shortened.
            val optional = if (mood.mood in listOf("flood", "goats", "crane"))
                c.resources.getIdentifier("mood_${mood.mood}", "drawable", c.packageName) else 0
            v.setImageViewResource(R.id.mood_picture, if (optional != 0) optional else if (mood.mood in listOf("flood", "goats", "crane")) R.drawable.mood_fire else picture)
            val task = p.getString("task", "") ?: ""
            val pickDay = p.getLong("pickDay", -1)
            val taskToday = pickDay < 0 || pickDay == troubleDay(now)
            v.setTextViewText(R.id.mood_line, if (task.isNotEmpty() && taskToday) "$task\n${mood.line}" else mood.line)
            val intent = Intent(c, MainActivity::class.java)
            if (mood.mood != "asleep" && now >= restUntil && !active && !(until > 0 && now < until + 7200000L)) {
                intent.setClass(c, GoActivity::class.java)
                val trouble = mood.mood in listOf("fire", "flood", "goats", "crane")
                if (mood.mood == "judging" || trouble) intent.putExtra("minutes", 10)
                intent.putExtra("fire", trouble)
            }
            v.setOnClickPendingIntent(R.id.nudge, tap(c, 4, intent))
            val manager = AppWidgetManager.getInstance(c)
            manager.updateAppWidget(manager.getAppWidgetIds(ComponentName(c, NudgeWidget::class.java)), v)
        }
    }
}
