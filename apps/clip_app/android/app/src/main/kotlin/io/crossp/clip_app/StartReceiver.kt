package io.crossp.clip_app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** Starts [SyncService] again after a restart of the phone, and after an update of the app. */
class StartReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            -> SyncService.startIfPaired(context)
        }
    }
}
