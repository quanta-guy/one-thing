package com.vkant.habit_tracker

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.PowerManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs.BackgroundMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterShellArgs
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private val focus by lazy { getSharedPreferences("focus", Context.MODE_PRIVATE) }
    // Do not inspect extras: even asking a foreign Bundle a question can unparcel it.
    private fun safeIntent(incoming: Intent) = Intent(this, MainActivity::class.java)
        .setAction(Intent.ACTION_MAIN)
        .setFlags(incoming.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY)

    override fun getCachedEngineId(): String? = null
    override fun getCachedEngineGroupId(): String? = null
    override fun getDartEntrypointFunctionName() = "main"
    override fun getDartEntrypointLibraryUri(): String? = null
    override fun getDartEntrypointArgs(): List<String> = emptyList()
    override fun getInitialRoute() = "/"
    override fun getBackgroundMode() = BackgroundMode.opaque
    override fun getFlutterShellArgs() = FlutterShellArgs(emptyArray<String>())
    override fun shouldRestoreAndSaveState() = false
    override fun shouldDestroyEngineWithHost() = true

    override fun onCreate(state: Bundle?) {
        setIntent(safeIntent(intent))
        super.onCreate(state)
    }

    override fun onNewIntent(intent: Intent) {
        val safe = safeIntent(intent)
        setIntent(safe)
        super.onNewIntent(safe)
    }

    override fun onStart() {
        super.onStart()
        Quiet.check(this)
        note("in")
    }

    /** The only thing a focus session watches: did the screen go off, or did another app take over? */
    override fun onStop() {
        note(if (getSystemService(PowerManager::class.java).isInteractive) "out" else "off")
        super.onStop()
    }

    private fun note(kind: String) {
        if (!focus.getBoolean("on", false)) return
        val events = focus.getString("events", "")
        focus.edit().putString("events", "$events${System.currentTimeMillis()}|$kind\n").commit()
    }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        MethodChannel(engine.dartExecutor.binaryMessenger, "inbox").setMethodCallHandler { call, result ->
            when (call.method) {
                "all" -> result.success(Inbox.all(this))
                "drop" -> { Inbox.drop(this, call.arguments as Int); result.success(null) }
                "speak" -> { startActivity(Intent(this, QuickAddActivity::class.java)); result.success(null) }
                "go" -> {
                    result.success(GoActivity.take(this))
                }
                "focusOn" -> {
                    val args = call.arguments
                    val until = if (args is Map<*, *>) (args["until"] as Number).toLong() else (args as Number).toLong()
                    focus.edit().putBoolean("on", until > 0).putString("events", "").commit()
                    val guard = if (args is Map<*, *>) (args["shieldUntil"] as? Number)?.toLong() ?: 0 else 0
                    val accepted = if (until > 0) {
                        val ok = Shield.raise(this, guard)
                        Quiet.set(this, if (ok) guard else 0)
                        ok
                    } else checkGuard(guard)
                    result.success(accepted)
                }
                "guard" -> {
                    val until = (call.arguments as Number).toLong()
                    result.success(checkGuard(until))
                }
                "focusEvents" -> result.success(focus.getString("events", "")!!.lines().filter { it.isNotEmpty() })
                "shield" -> result.success(Shield.enabled(this))
                "quiet" -> result.success(Quiet.enabled(this))
                "quietSettings" -> {
                    startActivity(Intent(android.provider.Settings.ACTION_NOTIFICATION_POLICY_ACCESS_SETTINGS))
                    result.success(null)
                }
                "shieldSettings" -> {
                    startActivity(Intent(android.provider.Settings.ACTION_ACCESSIBILITY_SETTINGS))
                    result.success(null)
                }
                "pin" -> {
                    val widget = when (call.arguments) {
                        "world" -> WorldWidget::class.java
                        "nudge" -> NudgeWidget::class.java
                        else -> MicWidget::class.java
                    }
                    val m = AppWidgetManager.getInstance(this)
                    result.success(m.isRequestPinAppWidgetSupported && m.requestPinAppWidget(ComponentName(this, widget), null, null))
                }
                "hasWidget" -> result.success(WorldWidget.ids(this).isNotEmpty())
                "nudge" -> {
                    getSharedPreferences("nudge", Context.MODE_PRIVATE).edit()
                        .putString("task", call.argument<String>("task") ?: "")
                        .putBoolean("hideTaskNames", call.argument<Boolean>("hideTaskNames") ?: false)
                        .putLong("pickDay", call.argument<Number>("pickDay")?.toLong() ?: -1)
                        .putInt("minutes", call.argument<Number>("minutes")?.toInt() ?: 25)
                        .putLong("lastActive", call.argument<Number>("lastActive")!!.toLong())
                        .putInt("startMinute", call.argument<Number>("startMinute")!!.toInt())
                        .putInt("endMinute", call.argument<Number>("endMinute")!!.toInt())
                        .putString("workDays", call.argument<List<Int>>("workDays")!!.joinToString(","))
                        .putLong("restUntil", call.argument<Number>("restUntil")?.toLong() ?: 0)
                        .putLong("troubleDay", call.argument<Number>("troubleDay")?.toLong() ?: -1)
                        .putBoolean("focusActive", call.argument<Boolean>("focusActive") ?: false)
                        .putLong("focusUntil", call.argument<Number>("focusUntil")!!.toLong()).commit()
                    NudgeWidget.refresh(this)
                    WorldWidget.refresh(this)
                    result.success(null)
                }
                "widget" -> {
                    call.argument<ByteArray>("image")?.let { File(filesDir, "widget.png").writeBytes(it) }
                    getSharedPreferences("widget", Context.MODE_PRIVATE).edit()
                        .putString("task", call.argument("task")).putString("button", call.argument("button")).commit()
                    WorldWidget.refresh(this)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun checkGuard(until: Long): Boolean {
        if (until == 0L) { Shield.raise(this, 0); Quiet.off(this); return true }
        Quiet.check(this)
        val active = Shield.matches(this, until)
        if (!active) { Shield.raise(this, 0); Quiet.off(this) }
        return active
    }
}
