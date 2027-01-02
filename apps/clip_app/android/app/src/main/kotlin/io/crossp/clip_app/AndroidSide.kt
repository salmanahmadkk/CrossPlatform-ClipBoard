package io.crossp.clip_app

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.app.NotificationManager
import android.app.StatusBarManager
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** What Dart can ask Android for. The other end is lib/src/android/android_system.dart. */
internal class AndroidSide(private val channel: MethodChannel) :
    FlutterPlugin,
    ActivityAware,
    MethodChannel.MethodCallHandler {
    private lateinit var context: Context
    private lateinit var surroundings: Surroundings
    private var activity: Activity? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        surroundings = Surroundings(context)
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) =
        channel.setMethodCallHandler(null)

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> result.success(
                mapOf(
                    "name" to deviceName(),
                    // Backups leave this folder out. The key must never leave the phone.
                    "folder" to context.noBackupFilesDir.path,
                ) + surroundings.now(),
            )
            "ready" -> {
                DartSide.onReady()
                result.success(null)
            }
            "show" -> {
                SyncService.show(
                    context,
                    isPaired = call.argument("isPaired")!!,
                    SyncService.Status(
                        isPaused = call.argument("isPaused")!!,
                        title = call.argument("title")!!,
                        text = call.argument("text")!!,
                    ),
                )
                result.success(null)
            }
            "setup" -> result.success(setup())
            "allowNotifications" -> withActivity(result, ::allowNotifications)
            "allowBackground" -> withActivity(result, ::allowBackground)
            "addTile" -> addTile { result.success(null) }
            else -> result.notImplemented()
        }
    }

    /** The name that the user gave this phone. */
    private fun deviceName(): String =
        Settings.Global.getString(context.contentResolver, Settings.Global.DEVICE_NAME)
            ?: "${Build.MANUFACTURER} ${Build.MODEL}"

    // What the user has to set up. Dart asks again whenever the app is back on the screen.

    private fun setup(): Map<String, Boolean> = mapOf(
        "notifications" to
            context.getSystemService(NotificationManager::class.java).areNotificationsEnabled(),
        "background" to context.getSystemService(PowerManager::class.java)
            .isIgnoringBatteryOptimizations(context.packageName),
        "tile" to Memory(context).hasTile,
        "canAddTile" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU),
    )

    private fun withActivity(result: MethodChannel.Result, action: (Activity) -> Unit) {
        activity?.let(action)
        result.success(null)
    }

    private fun allowNotifications(activity: Activity) {
        val memory = Memory(context)
        // After two refusals, Android doesn't show its question any more.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            (
                !memory.hasAskedForNotifications ||
                    activity.shouldShowRequestPermissionRationale(Manifest.permission.POST_NOTIFICATIONS)
                )
        ) {
            memory.hasAskedForNotifications = true
            activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 0)
        } else {
            activity.startActivity(
                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName),
            )
        }
    }

    // Google Play only allows this question to some apps, but this one is made for direct
    // downloads. Without it, many phones stop the service after a while.
    @SuppressLint("BatteryLife")
    private fun allowBackground(activity: Activity) {
        try {
            activity.startActivity(
                Intent(
                    Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                    Uri.fromParts("package", context.packageName, null),
                ),
            )
        } catch (_: ActivityNotFoundException) {
            activity.startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
        }
    }

    /** Offers the tile to the user. Only Android 13+ can do that. */
    private fun addTile(onAnswer: () -> Unit) {
        val activity = activity
        if (activity == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            onAnswer()
            return
        }
        activity.getSystemService(StatusBarManager::class.java).requestAddTileService(
            ComponentName(activity, SendClipboardTileService::class.java),
            activity.getString(R.string.send_clipboard),
            Icon.createWithResource(activity, R.drawable.ic_send_clipboard),
            activity.mainExecutor,
        ) { code ->
            if (code == StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ADDED ||
                code == StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ALREADY_ADDED
            ) {
                Memory(context).hasTile = true
            }
            onAnswer()
        }
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivity() {
        activity = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) =
        onAttachedToActivity(binding)

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()
}
