package io.crossp.clip_app

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.StatusBarManager
import android.content.ComponentName
import android.content.pm.PackageManager
import android.graphics.drawable.Icon
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Spike E. The Dart side is lib/src/phone_checks.dart.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "io.crossp.clipboard/phone_checks")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "results" -> result.success(ClipboardReads.all().map(ClipboardRead::toMap))
                    "addTile" -> addTile(result)
                    "showNotification" -> {
                        showNotification()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /** Android 13+ can offer to add the tile, so the user doesn't have to look for it. */
    private fun addTile(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return result.success(false)
        getSystemService(StatusBarManager::class.java).requestAddTileService(
            ComponentName(this, SendClipboardTileService::class.java),
            getString(R.string.send_clipboard),
            Icon.createWithResource(this, R.drawable.ic_send_clipboard),
            mainExecutor,
        ) { code ->
            result.success(
                code == StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ADDED ||
                    code == StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ALREADY_ADDED,
            )
        }
    }

    /** Stands in for the sync service's notification and its "Send clipboard" button (Phase 3). */
    private fun showNotification() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            return requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), NOTIFICATION_REQUEST)
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return

        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL_ID, "Clipboard sync", NotificationManager.IMPORTANCE_LOW),
        )
        val icon = Icon.createWithResource(this, R.drawable.ic_send_clipboard)
        val send = PendingIntent.getActivity(
            this,
            1,
            SendClipboardActivity.intent(this, "notification"),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        manager.notify(
            1,
            Notification.Builder(this, CHANNEL_ID)
                .setSmallIcon(icon)
                .setContentTitle("Clipboard sync (test)")
                .setContentText("Copy something, then tap Send clipboard.")
                .addAction(Notification.Action.Builder(icon, getString(R.string.send_clipboard), send).build())
                .build(),
        )
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == NOTIFICATION_REQUEST && grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            showNotification()
        }
    }

    private companion object {
        const val CHANNEL_ID = "sync"
        const val NOTIFICATION_REQUEST = 1
    }
}
