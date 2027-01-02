package io.crossp.clip_app

import android.os.Bundle
import io.crossp.clip_platform.PhoneClipboard

/**
 * Sends the clipboard, for the tile and the button in the notification.
 *
 * Android 10+ only lets the app that has input focus read the clipboard, so they can't do it
 * themselves. This activity takes the focus for a moment.
 */
class SendClipboardActivity : SendActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handler.postDelayed({ send(mapOf("error" to "no_focus")) }, 3000)
    }

    // onResume is too early: the window doesn't have focus yet, and the read returns nothing.
    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) send(PhoneClipboard(this).read("$packageName.clip-id"))
    }
}
