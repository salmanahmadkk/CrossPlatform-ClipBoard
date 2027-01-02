package io.crossp.clip_platform

import android.annotation.SuppressLint
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.os.PersistableBundle
import android.text.Html

/**
 * The clipboard of this phone.
 *
 * Android 10+ only lets the app with input focus read it, or hear about changes. Writing works in
 * the background too.
 */
@SuppressLint("InlinedApi") // The names of the extras are only strings. Older versions ignore them.
class PhoneClipboard(context: Context) {
    val manager: ClipboardManager = context.getSystemService(ClipboardManager::class.java)

    /** When the clip that is there now was copied. Null if there is none, or without focus. */
    val copiedAt: Long?
        get() = manager.primaryClipDescription?.timestamp

    /**
     * What is on the clipboard now, in the form that `ClipboardEvent.fromMap` in Dart reads.
     * Empty if there is nothing, or without focus.
     */
    fun read(markerFormat: String): Map<String, Any?> {
        // Look at the description first: it says if this is a password, and it doesn't make Android
        // show "pasted from your clipboard".
        val description = manager.primaryClipDescription ?: return emptyMap()
        lastRead = description.timestamp
        val clipId = description.extras?.getString(markerFormat)
        val concealed = description.extras?.getBoolean(ClipDescription.EXTRA_IS_SENSITIVE) ?: false
        return mapOf(
            "changeCount" to description.timestamp,
            "copiedAt" to description.timestamp,
            "formats" to (0 until description.mimeTypeCount).map(description::getMimeType),
            "fromSync" to (clipId != null),
            "clipId" to clipId,
            "concealed" to concealed,
            "text" to if (concealed) null else manager.primaryClip?.let(::textOf),
        )
    }

    /** Puts [text] on the clipboard, marked with [clipId]. */
    fun write(text: String, markerFormat: String, clipId: String) = write(text) {
        putString(markerFormat, clipId)
        putBoolean(ClipDescription.EXTRA_IS_REMOTE_DEVICE, true)
    }

    /** Puts [text] on the clipboard, with these extras. */
    fun write(text: String, extras: PersistableBundle.() -> Unit) {
        val clip = ClipData.newPlainText("text", text)
        clip.description.extras = PersistableBundle().apply(extras)
        manager.setPrimaryClip(clip)
    }

    private fun textOf(clip: ClipData): String? = (0 until clip.itemCount)
        .mapNotNull { textOf(clip.getItemAt(it)) }
        .takeIf { it.isNotEmpty() }
        ?.joinToString("\n")

    private fun textOf(item: ClipData.Item): CharSequence? = item.text
        ?: item.uri?.takeIf { it.scheme == "https" || it.scheme == "http" }?.toString()
        ?: item.htmlText?.let { Html.fromHtml(it, Html.FROM_HTML_MODE_COMPACT) }

    companion object {
        /** [copiedAt] of the last clip that any part of this app has read. */
        var lastRead = 0L
            internal set
    }
}
