package io.crossp.clip_app

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.drawable.Icon
import android.os.IBinder
import android.util.Log

/**
 * Keeps the [DartSide] running in the background, so that the other devices can reach this phone.
 * For that, Android wants a notification. A tap on it sends the clipboard.
 */
class SyncService : Service() {
    /** What the notification says. */
    data class Status(val isPaused: Boolean, val title: String, val text: String)

    private var isInForeground = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        running = this
        wasSwipedAway = false
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL, getString(R.string.sharing), NotificationManager.IMPORTANCE_LOW).apply {
                setShowBadge(false)
            },
        )
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // Only once: it also shows the notification, and the user may have swiped that away.
        if (!isInForeground) {
            try {
                startForeground(
                    NOTIFICATION,
                    notification(),
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE,
                )
            } catch (error: IllegalStateException) {
                // Android 12+ doesn't always allow it from the background.
                Log.w(DartSide.TAG, "The service may not run now: ${error.message}")
                stopSelf()
                return START_NOT_STICKY
            }
            isInForeground = true
        }
        DartSide.start(this)
        when (intent?.action) {
            PAUSE -> DartSide.call("pause", true)
            RESUME -> DartSide.call("pause", false)
            SWIPED_AWAY -> wasSwipedAway = true
        }
        return START_STICKY // If Android needs the memory, it starts the service again later.
    }

    override fun onDestroy() {
        running = null
        super.onDestroy()
    }

    private fun notification(): Notification {
        val status = status ?: Status(false, getString(R.string.sharing_is_on), "")
        val icon = Icon.createWithResource(this, R.drawable.ic_send_clipboard)
        fun button(text: Int, intent: PendingIntent) =
            Notification.Action.Builder(icon, getString(text), intent).build()

        val builder = Notification.Builder(this, CHANNEL)
            .setSmallIcon(icon)
            .setColor(getColor(R.color.ink))
            .setContentTitle(status.title)
            .setContentText(status.text)
            .setDeleteIntent(command(SWIPED_AWAY))
            .setShowWhen(false)
            .setOngoing(true)
        if (status.isPaused) {
            builder.setContentIntent(open(MainActivity::class.java))
                .addAction(button(R.string.resume, command(RESUME)))
        } else {
            // Samsung phones only show the buttons after another tap. So the rest of the
            // notification sends, too.
            val send = open(SendClipboardActivity::class.java)
            builder.setContentIntent(send)
                .addAction(button(R.string.send_clipboard, send))
                .addAction(button(R.string.pause, command(PAUSE)))
        }
        return builder.build()
    }

    private fun open(activity: Class<out Activity>) = PendingIntent.getActivity(
        this,
        0,
        Intent(this, activity).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        FLAGS,
    )

    private fun command(action: String) =
        PendingIntent.getService(this, 0, Intent(action, null, this, SyncService::class.java), FLAGS)

    companion object {
        private const val CHANNEL = "sync"
        private const val NOTIFICATION = 1
        private const val PAUSE = "pause"
        private const val RESUME = "resume"
        private const val SWIPED_AWAY = "swiped away"
        private const val FLAGS = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT

        private var running: SyncService? = null
        private var status: Status? = null

        /** Android 13+ lets the user swipe it away. Then a new clip must not bring it back. */
        private var wasSwipedAway = false

        /** Runs the service if there is any paired device, and updates its notification. */
        fun show(context: Context, isPaired: Boolean, status: Status) {
            Memory(context).isPaired = isPaired
            this.status = status
            val running = running
            when {
                !isPaired -> running?.stopSelf()
                running == null -> startIfPaired(context)
                !wasSwipedAway -> running.getSystemService(NotificationManager::class.java)
                    .notify(NOTIFICATION, running.notification())
            }
        }

        /** Starts the service, unless there is no paired device. */
        fun startIfPaired(context: Context) {
            if (running != null || !Memory(context).isPaired) return
            try {
                context.startForegroundService(Intent(context, SyncService::class.java))
            } catch (error: IllegalStateException) {
                // Android 12+ doesn't always allow it from the background.
                Log.w(DartSide.TAG, "The service may not start now: ${error.message}")
            }
        }
    }
}
