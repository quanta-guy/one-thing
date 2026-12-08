package com.vkant.habit_tracker

import android.accessibilityservice.AccessibilityService
import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.SystemClock
import android.provider.Settings
import android.view.accessibility.AccessibilityEvent
import android.widget.TextView

/** Only Focus mode blocks apps. The latest deadline wins, including zero to stop immediately. */
object Shield {
    private fun prefs(c: Context) = c.getSharedPreferences("shield", Context.MODE_PRIVATE)

    fun raise(c: Context, until: Long): Boolean {
        val deadline = guardDeadline(until, System.currentTimeMillis(), SystemClock.elapsedRealtime())
        val boot = bootCount(c)
        if (deadline == 0L || boot < 0) {
            prefs(c).edit().clear().commit()
            return until == 0L
        }
        val p = prefs(c)
        val saved = p.edit().putLong("until", until).putLong("elapsedUntil", deadline).putInt("boot", boot).commit()
        if (!saved) p.edit().clear().commit()
        return saved
    }

    /** A reboot or an expired monotonic deadline opens the apps, regardless of wall time. */
    fun left(c: Context): Long {
        val p = prefs(c)
        val left = guardLeft(p.getLong("elapsedUntil", 0), p.getInt("boot", -1), SystemClock.elapsedRealtime(), bootCount(c))
        if (left == 0L) p.edit().clear().commit()
        return left
    }

    fun matches(c: Context, until: Long) = left(c) > 0 && prefs(c).getLong("until", 0) == until

    fun enabled(c: Context): Boolean {
        val mine = ComponentName(c, ShieldService::class.java)
        return Settings.Secure.getString(c.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES).orEmpty()
            .split(':').any { ComponentName.unflattenFromString(it) == mine }
    }
}

/**
 * Android reports window openings in Instagram and Snapchat. This service ignores their text,
 * cannot retrieve the rest of the screen, and is not told about other apps.
 */
class ShieldService : AccessibilityService() {
    override fun onAccessibilityEvent(event: AccessibilityEvent) {
        if (Shield.left(this) == 0L) return
        performGlobalAction(GLOBAL_ACTION_HOME)
        startActivity(Intent(this, BlockedActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    override fun onInterrupt() = Unit
}

/** What appears instead of the blocked app. */
class BlockedActivity : Activity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        setContentView(R.layout.blocked)
        findViewById<TextView>(R.id.back).setOnClickListener {
            startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            finish()
        }
    }

    override fun onResume() {
        super.onResume()
        val minutes = (Shield.left(this) + 59_999) / 60_000
        if (minutes == 0L) return finish()
        findViewById<TextView>(R.id.left).text = getString(R.string.blocked_left, minutes)
    }
}
