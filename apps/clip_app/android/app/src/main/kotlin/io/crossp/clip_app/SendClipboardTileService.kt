package io.crossp.clip_app

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.Intent
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService

/** The "Send clipboard" tile in the Quick Settings. One tap opens [SendClipboardActivity]. */
class SendClipboardTileService : TileService() {
    override fun onTileAdded() {
        Memory(this).hasTile = true
    }

    override fun onTileRemoved() {
        Memory(this).hasTile = false
    }

    override fun onStartListening() {
        Memory(this).hasTile = true // It may be there since before onTileAdded existed.
        qsTile?.run {
            state = Tile.STATE_INACTIVE
            updateTile()
        }
    }

    override fun onClick() = if (isLocked) unlockAndRun(::send) else send()

    @SuppressLint("StartActivityAndCollapseDeprecated")
    private fun send() {
        val intent = Intent(this, SendClipboardActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
            startActivityAndCollapse(PendingIntent.getActivity(this, 0, intent, flags))
        } else {
            @Suppress("DEPRECATION")
            startActivityAndCollapse(intent)
        }
    }
}
