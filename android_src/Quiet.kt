package com.vkant.habit_tracker

import android.app.AlarmManager
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Parcel
import android.os.SystemClock
import android.util.Base64
import android.util.Log

/** DND policy access never gives this app access to notification contents. */
object Quiet {
    private fun prefs(c: Context) = c.getSharedPreferences("quiet", Context.MODE_PRIVATE)
    private fun manager(c: Context) = c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    fun enabled(c: Context) = Build.VERSION.SDK_INT >= 23 && manager(c).isNotificationPolicyAccessGranted
    private fun ownRule(c: Context) = Build.VERSION.SDK_INT >= 35 && c.applicationInfo.targetSdkVersion >= 35
    private fun alarm(c: Context) = PendingIntent.getBroadcast(c, 0, Intent(c, QuietReceiver::class.java),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)

    private fun schedule(c: Context, until: Long): Boolean = try {
        val alarms = c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        if (Build.VERSION.SDK_INT >= 23) alarms.setExactAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, until, alarm(c))
        else alarms.setExact(AlarmManager.ELAPSED_REALTIME_WAKEUP, until, alarm(c))
        true
    } catch (e: RuntimeException) {
        Log.w("Quiet", "Could not arm cleanup", e)
        false
    }

    fun set(c: Context, until: Long) {
        val deadline = guardDeadline(until, System.currentTimeMillis(), SystemClock.elapsedRealtime())
        val boot = bootCount(c)
        if (deadline == 0L || boot < 0) { off(c); return }
        if (!enabled(c)) return
        val p = prefs(c)
        try {
            // Arm cleanup before changing DND, so even a killed process cannot leave it on.
            if (!schedule(c, deadline)) { off(c); return }
            if (!p.getBoolean("active", false)) {
                val edit = p.edit().putBoolean("active", true)
                if (!ownRule(c)) {
                    edit.putString("policy", encode(manager(c).notificationPolicy))
                        .putInt("filter", manager(c).currentInterruptionFilter)
                }
                kotlin.check(edit.commit())
            }
            val hidden = if (Build.VERSION.SDK_INT >= 28)
                NotificationManager.Policy.SUPPRESSED_EFFECT_SCREEN_OFF or NotificationManager.Policy.SUPPRESSED_EFFECT_SCREEN_ON or
                    NotificationManager.Policy.SUPPRESSED_EFFECT_PEEK or NotificationManager.Policy.SUPPRESSED_EFFECT_STATUS_BAR or
                    NotificationManager.Policy.SUPPRESSED_EFFECT_NOTIFICATION_LIST
                else NotificationManager.Policy.SUPPRESSED_EFFECT_SCREEN_OFF or NotificationManager.Policy.SUPPRESSED_EFFECT_SCREEN_ON
            val applied = NotificationManager.Policy(
                NotificationManager.Policy.PRIORITY_CATEGORY_CALLS or NotificationManager.Policy.PRIORITY_CATEGORY_ALARMS,
                NotificationManager.Policy.PRIORITY_SENDERS_ANY, NotificationManager.Policy.PRIORITY_SENDERS_ANY, hidden)
            kotlin.check(p.edit().putLong("until", until).putLong("elapsedUntil", deadline).putInt("boot", boot)
                .putString("appliedPolicy", encode(applied))
                .putInt("appliedFilter", NotificationManager.INTERRUPTION_FILTER_PRIORITY).commit())
            manager(c).setNotificationPolicy(applied)
            // Android may normalize the policy. Compare against what it actually kept.
            if (!ownRule(c)) kotlin.check(p.edit().putString("appliedPolicy", encode(manager(c).notificationPolicy)).commit())
            manager(c).setInterruptionFilter(NotificationManager.INTERRUPTION_FILTER_PRIORITY)
        } catch (e: RuntimeException) {
            Log.w("Quiet", "Could not start quiet mode", e)
            off(c)
        }
    }

    private fun encode(policy: NotificationManager.Policy): String {
        val parcel = Parcel.obtain()
        try {
            policy.writeToParcel(parcel, 0)
            return Base64.encodeToString(parcel.marshall(), Base64.NO_WRAP)
        } finally { parcel.recycle() }
    }

    private fun decode(value: String): NotificationManager.Policy {
        val bytes = Base64.decode(value, Base64.NO_WRAP)
        val parcel = Parcel.obtain()
        try {
            parcel.unmarshall(bytes, 0, bytes.size)
            parcel.setDataPosition(0)
            return NotificationManager.Policy.CREATOR.createFromParcel(parcel)
        } finally { parcel.recycle() }
    }

    fun off(c: Context) {
        val p = prefs(c)
        if (p.getBoolean("active", false)) {
            if (!enabled(c)) {
                // Keep the snapshot if access was revoked; restore it when access returns.
                p.edit().putLong("until", 0).putLong("elapsedUntil", 0).commit()
                return
            }
            try {
                if (ownRule(c)) {
                    // With target 35+, ALL deactivates only our implicit rule, never the user's DND.
                    manager(c).setInterruptionFilter(NotificationManager.INTERRUPTION_FILTER_ALL)
                } else {
                    val applied = p.getString("appliedPolicy", null)
                    if (applied != null && manager(c).notificationPolicy == decode(applied)) {
                        manager(c).setNotificationPolicy(decode(p.getString("policy", "")!!))
                    }
                    if (manager(c).currentInterruptionFilter == p.getInt("appliedFilter", -1)) {
                        manager(c).setInterruptionFilter(p.getInt("filter", NotificationManager.INTERRUPTION_FILTER_ALL))
                    }
                }
            } catch (e: RuntimeException) {
                Log.w("Quiet", "Could not restore quiet mode; will retry", e)
                p.edit().putLong("until", 0).putLong("elapsedUntil", 0).commit()
                schedule(c, SystemClock.elapsedRealtime() + 60_000)
                return
            }
        }
        p.edit().clear().commit()
        (c.getSystemService(Context.ALARM_SERVICE) as AlarmManager).cancel(alarm(c))
    }

    fun check(c: Context) {
        val p = prefs(c)
        val until = p.getLong("elapsedUntil", 0)
        if (guardLeft(until, p.getInt("boot", -1), SystemClock.elapsedRealtime(), bootCount(c)) == 0L) {
            off(c)
        } else if (!schedule(c, until)) off(c)
    }
}

class QuietReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        Shield.left(context)
        Quiet.check(context)
    }
}
