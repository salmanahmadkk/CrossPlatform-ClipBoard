package io.crossp.clip_app

import android.content.BroadcastReceiver
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.os.PersistableBundle
import org.json.JSONArray
import org.json.JSONObject

/**
 * Lets `adb shell` run the Spike E checks. Debug builds only, and only the shell may call it.
 *
 * - `--es write "some text"` copies that text while the app is in the background, the way a clip
 *   from another device will arrive. Add `--ez sensitive true` to mark it as a password.
 * - It always answers with JSON: the reads so far, and whether reading the clipboard from here,
 *   without [SendClipboardActivity], works.
 */
class PhoneCheckReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val clipboard = context.getSystemService(ClipboardManager::class.java)
        intent.getStringExtra("write")?.let { text ->
            val clip = ClipData.newPlainText("CrossPlatform ClipBoard", text)
            if (intent.getBooleanExtra("sensitive", false)) {
                clip.description.extras = PersistableBundle().apply {
                    putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true)
                }
            }
            clipboard.setPrimaryClip(clip)
        }
        resultData = JSONObject()
            .put("backgroundReadWorks", clipboard.primaryClip != null)
            .put("reads", JSONArray(ClipboardReads.all().map { JSONObject(it.toMap()) }))
            .toString()
    }
}
