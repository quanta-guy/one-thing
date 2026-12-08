package com.vkant.habit_tracker

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.SystemClock
import android.provider.Settings

/** Private widget entry point. The exported Flutter activity never accepts commands. */
class GoActivity : Activity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val minutes = intent.getIntExtra("minutes", 0)
        if (minutes == 0 || minutes in listOf(10, 25, 50)) {
            val saved = prefs(this).edit().clear().putInt("minutes", minutes)
                .putBoolean("fire", intent.getBooleanExtra("fire", false))
                .putLong("at", SystemClock.elapsedRealtime()).putInt("boot", bootCount(this)).commit()
            if (saved) startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
        finish()
    }

    companion object {
        private fun prefs(c: Context) = c.getSharedPreferences("go", Context.MODE_PRIVATE)

        fun take(c: Context): Any {
            val p = prefs(c)
            val fresh = p.contains("at") && freshGo(p.getLong("at", -1), p.getInt("boot", -1),
                SystemClock.elapsedRealtime(), bootCount(c))
            val minutes = p.getInt("minutes", 0)
            val request = if (fresh && (minutes == 0 || minutes in listOf(10, 25, 50)))
                mapOf("minutes" to minutes.takeIf { it != 0 }, "fire" to p.getBoolean("fire", false)) else false
            return if (p.edit().clear().commit()) request else false
        }
    }
}

fun bootCount(c: Context) = Settings.Global.getInt(c.contentResolver, Settings.Global.BOOT_COUNT, -1)
