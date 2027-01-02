package io.crossp.clip_app

import android.app.Activity
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.MotionEvent
import android.widget.Toast

/**
 * An invisible activity that sends something to the paired devices, tells the user what became of
 * it, and is gone again.
 */
abstract class SendActivity : Activity() {
    protected val handler = Handler(Looper.getMainLooper())
    private var hasSent = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // As small as possible, so that the status bar keeps the colors of the app below.
        window.setLayout(1, 1)
        SyncService.startIfPaired(this) // If Android or the user has stopped it.
        DartSide.start(this)
    }

    /** Sends [clip], in the form that `ClipboardEvent.fromMap` in Dart reads. */
    protected fun send(clip: Map<String, Any?>) {
        if (hasSent) return
        hasSent = true
        DartSide.call("send", clip) { message ->
            Toast.makeText(applicationContext, message as String, Toast.LENGTH_LONG).show()
            finish()
        }
        // The answer comes at once, unless a device is away. Wait for it: while an app is on the
        // screen, Android shows all its messages. In the background it only shows a few of them,
        // and none if the notifications are off.
        handler.postDelayed(::finish, 1500)
    }

    /** The user wants to go on with the app below. */
    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (hasSent) finish()
        return true
    }

    override fun onDestroy() {
        handler.removeCallbacksAndMessages(null)
        super.onDestroy()
    }
}
