package com.vkant.habit_tracker

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.speech.RecognizerIntent
import android.widget.Toast
import org.json.JSONArray

/** To-dos that were spoken but not yet picked up by the main app. */
object Inbox {
    private fun prefs(c: Context) = c.getSharedPreferences("inbox", Context.MODE_PRIVATE)

    @Synchronized
    fun all(c: Context): List<String> {
        val a = JSONArray(prefs(c).getString("items", "[]"))
        return List(a.length()) { a.getString(it) }
    }

    @Synchronized
    fun add(c: Context, text: String) = save(c, all(c) + text)

    @Synchronized
    fun drop(c: Context, count: Int) = save(c, all(c).drop(count))

    private fun save(c: Context, items: List<String>) {
        prefs(c).edit().putString("items", JSONArray(items).toString()).commit()
    }
}

/**
 * Opens straight into the phone's speech prompt and saves what was said as a to-do.
 * Opened by the app or the mic widget. It ignores everything in the intent that starts it.
 */
class QuickAddActivity : Activity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        if (state != null) return
        val ask = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            .putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
            .putExtra(RecognizerIntent.EXTRA_PROMPT, "What needs doing?")
        try {
            startActivityForResult(ask, 1)
        } catch (e: ActivityNotFoundException) {
            Toast.makeText(this, "No speech input on this phone", Toast.LENGTH_LONG).show()
            finish()
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(request: Int, result: Int, data: Intent?) {
        val said = data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)?.firstOrNull()?.trim()?.take(500)
        if (result == RESULT_OK && !said.isNullOrEmpty()) {
            val text = said.replaceFirstChar { it.uppercase() }
            Inbox.add(this, text)
            Toast.makeText(this, "Added: $text", Toast.LENGTH_LONG).show()
        }
        finish()
    }
}
