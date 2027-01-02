package io.crossp.clip_app

import android.content.Intent
import android.os.Bundle

/** "Send to my devices" in the share menu of other apps, and in the menu of selected text. */
class SendTextActivity : SendActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val text = intent.getCharSequenceExtra(Intent.EXTRA_PROCESS_TEXT)
            ?: intent.getCharSequenceExtra(Intent.EXTRA_TEXT)
        send(mapOf("formats" to listOf("text/plain"), "text" to text?.toString()))
    }
}
