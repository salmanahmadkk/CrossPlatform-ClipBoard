package io.crossp.clip_app

import android.app.Activity
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.widget.Toast

/**
 * Invisible activity that reads the clipboard once and closes (Spike E).
 *
 * Android 10+ only lets the app that has input focus read the clipboard, so the tile and the
 * notification button can't read it themselves. This activity takes focus for a moment instead.
 * In Phase 3 it hands the clip to the sync engine. For now the clip goes to [ClipboardReads].
 */
class SendClipboardActivity : Activity() {
    private val handler = Handler(Looper.getMainLooper())
    private var startedAt = 0L
    private var done = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // The tile passes the time of the tap. A notification button can't.
        startedAt = intent.getLongExtra(EXTRA_TAPPED_AT, SystemClock.elapsedRealtime())
        handler.postDelayed({ finishWith("no focus") }, FOCUS_TIMEOUT_MS)
    }

    // onResume is too early: the window doesn't have focus yet, and the read returns nothing.
    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus && !done) readClipboard()
    }

    private fun readClipboard() {
        val clipboard = getSystemService(ClipboardManager::class.java)
        // Look at the description first: it says if this is a password, and reading only the
        // description doesn't show Android's "pasted from your clipboard" message.
        val description = clipboard.primaryClipDescription ?: return finishWith("empty")
        val types = (0 until description.mimeTypeCount).map(description::getMimeType)
        if (description.isSensitive) return finishWith("sensitive", types)

        val text = clipboard.primaryClip?.getItemAt(0)?.text?.toString()
        finishWith("read", types, text)
    }

    private fun finishWith(outcome: String, types: List<String> = emptyList(), text: String? = null) {
        if (done) return
        done = true
        handler.removeCallbacksAndMessages(null)
        val read = ClipboardRead(
            trigger = intent.getStringExtra(EXTRA_TRIGGER) ?: "unknown",
            outcome = outcome,
            types = types,
            text = text,
            millis = SystemClock.elapsedRealtime() - startedAt,
        )
        ClipboardReads.add(read)

        val size = "${text?.length ?: 0} characters"
        Log.i(TAG, "${read.trigger}: $outcome, $types, $size, ${read.millis} ms")
        Toast.makeText(
            this,
            when (outcome) {
                "read" -> "Clipboard read: $size"
                "empty" -> "The clipboard is empty"
                "sensitive" -> "Not read: this looks like a password"
                else -> "Couldn't read the clipboard"
            },
            Toast.LENGTH_SHORT,
        ).show()
        finish()
    }

    override fun onDestroy() {
        handler.removeCallbacksAndMessages(null)
        super.onDestroy()
    }

    private val ClipDescription.isSensitive: Boolean
        get() = extras?.getBoolean(
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                ClipDescription.EXTRA_IS_SENSITIVE
            } else {
                "android.content.extra.IS_SENSITIVE"
            },
        ) ?: false

    companion object {
        private const val TAG = "ClipboardSpike"
        private const val EXTRA_TRIGGER = "trigger"
        private const val EXTRA_TAPPED_AT = "tappedAt"
        private const val FOCUS_TIMEOUT_MS = 3000L

        /** [tappedAt] is from [SystemClock.elapsedRealtime], or null if the time isn't known. */
        fun intent(context: Context, trigger: String, tappedAt: Long? = null): Intent =
            Intent(context, SendClipboardActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                .putExtra(EXTRA_TRIGGER, trigger)
                .apply { if (tappedAt != null) putExtra(EXTRA_TAPPED_AT, tappedAt) }
    }
}
