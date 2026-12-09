package com.vkant.habit_tracker

import android.app.AppOpsManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.PixelFormat
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Process
import android.os.SystemClock
import android.provider.Settings
import android.util.Log
import android.view.LayoutInflater
import android.view.View
import android.view.WindowManager
import android.widget.TextView

/** Only Focus mode blocks apps. The latest deadline wins, including zero to stop immediately. */
object Shield {
    val blocked = setOf("com.instagram.android", "com.snapchat.android")
    private fun prefs(c: Context) = c.getSharedPreferences("shield", Context.MODE_PRIVATE)

    fun raise(c: Context, until: Long): Boolean {
        val deadline = guardDeadline(until, System.currentTimeMillis(), SystemClock.elapsedRealtime())
        val boot = bootCount(c)
        if (deadline == 0L || boot < 0) {
            prefs(c).edit().clear().commit()
            c.stopService(Intent(c, ShieldService::class.java))
            return until == 0L
        }
        val p = prefs(c)
        val saved = p.edit().putLong("until", until).putLong("elapsedUntil", deadline).putInt("boot", boot).commit()
        if (!saved) p.edit().clear().commit() else start(c)
        return saved
    }

    /** A reboot or an expired monotonic deadline opens the apps, regardless of wall time. */
    fun left(c: Context): Long {
        val p = prefs(c)
        val left = guardLeft(p.getLong("elapsedUntil", 0), p.getInt("boot", -1), SystemClock.elapsedRealtime(), bootCount(c))
        if (left == 0L) p.edit().clear().commit()
        return left
    }

    fun matches(c: Context, until: Long) = (left(c) > 0 && prefs(c).getLong("until", 0) == until).also { if (it) start(c) }

    /** Called only while the app is on screen, so Android allows starting the foreground service. */
    private fun start(c: Context) {
        if (!enabled(c)) return
        try {
            val i = Intent(c, ShieldService::class.java)
            if (Build.VERSION.SDK_INT >= 26) c.startForegroundService(i) else c.startService(i)
        } catch (e: RuntimeException) {
            Log.w("Shield", "Could not start the blocker", e)
        }
    }

    fun usage(c: Context): Boolean {
        val ops = c.getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
        @Suppress("DEPRECATION")
        val mode = if (Build.VERSION.SDK_INT >= 29) ops.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), c.packageName)
        else ops.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), c.packageName)
        return mode == AppOpsManager.MODE_ALLOWED
    }

    fun overlay(c: Context) = Build.VERSION.SDK_INT < 23 || Settings.canDrawOverlays(c)

    fun enabled(c: Context) = usage(c) && overlay(c)

    /** The first missing grant, so two taps on the switch finish the setup. */
    fun settings(c: Context): Intent {
        val app = Uri.parse("package:${c.packageName}")
        return if (!usage(c)) Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS)
        else if (!overlay(c)) Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, app)
        else Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, app)
    }
}

/**
 * Runs only during Focus mode. Once a second it asks Android which app last came to the front,
 * and covers Instagram or Snapchat with the block screen. It never reads anything inside an app.
 * No accessibility service, so banking and UPI apps keep working.
 */
class ShieldService : Service() {
    private val loop = Handler(Looper.getMainLooper())
    private var since = 0L
    private var top: String? = null
    private var cover: View? = null

    private val tick = object : Runnable {
        override fun run() {
            if (Shield.left(this@ShieldService) == 0L || !Shield.enabled(this@ShieldService)) return stopSelf()
            check()
            loop.postDelayed(this, 1000)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val channel = "shield"
        if (Build.VERSION.SDK_INT >= 26) {
            (getSystemService(NOTIFICATION_SERVICE) as NotificationManager).createNotificationChannel(
                NotificationChannel(channel, "App block", NotificationManager.IMPORTANCE_LOW))
        }
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        @Suppress("DEPRECATION")
        val note = (if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, channel) else Notification.Builder(this))
            .setSmallIcon(android.R.drawable.ic_lock_idle_lock).setContentTitle("Focus mode")
            .setContentText("Instagram and Snapchat are blocked").setContentIntent(open).setOngoing(true).build()
        try {
            if (Build.VERSION.SDK_INT >= 34) startForeground(1, note, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
            else startForeground(1, note)
        } catch (e: RuntimeException) {
            Log.w("Shield", "Foreground start refused", e)
            stopSelf()
            return START_NOT_STICKY
        }
        if (since == 0L) {
            since = System.currentTimeMillis() - 60 * 60_000
            loop.post(tick)
        }
        return START_NOT_STICKY
    }

    /** Follows app-to-front events since the last check; the newest one is the app on screen. */
    private fun check() {
        val now = System.currentTimeMillis()
        val events = (getSystemService(USAGE_STATS_SERVICE) as UsageStatsManager).queryEvents(since, now)
        val e = UsageEvents.Event()
        while (events.getNextEvent(e)) {
            @Suppress("DEPRECATION")
            if (e.eventType == UsageEvents.Event.MOVE_TO_FOREGROUND) top = e.packageName
        }
        since = now
        if (top in Shield.blocked) show() else hide()
    }

    private fun show() {
        val minutes = (Shield.left(this) + 59_999) / 60_000
        cover?.let { it.findViewById<TextView>(R.id.left).text = getString(R.string.blocked_left, minutes); return }
        val view = LayoutInflater.from(this).inflate(R.layout.blocked, null)
        view.findViewById<TextView>(R.id.left).text = getString(R.string.blocked_left, minutes)
        view.findViewById<View>(R.id.back).setOnClickListener {
            startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            hide()
        }
        @Suppress("DEPRECATION")
        val type = if (Build.VERSION.SDK_INT >= 26) WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY else WindowManager.LayoutParams.TYPE_PHONE
        val params = WindowManager.LayoutParams(WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT,
            type, WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN, PixelFormat.OPAQUE)
        try {
            (getSystemService(WINDOW_SERVICE) as WindowManager).addView(view, params)
            cover = view
        } catch (e: RuntimeException) {
            Log.w("Shield", "Could not show the block screen", e)
        }
    }

    private fun hide() {
        cover?.let { runCatching { (getSystemService(WINDOW_SERVICE) as WindowManager).removeView(it) } }
        cover = null
    }

    override fun onDestroy() {
        loop.removeCallbacks(tick)
        hide()
        super.onDestroy()
    }
}
