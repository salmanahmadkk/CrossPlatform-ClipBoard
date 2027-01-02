package io.crossp.clip_platform

import android.app.Activity
import android.content.ClipboardManager
import android.view.ViewTreeObserver
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Watches and writes the Android clipboard for CrossPlatform ClipBoard.
 *
 * It can only watch while the app has input focus. When the app comes back to the screen, it
 * reports what was copied in another app meanwhile.
 */
class ClipPlatformPlugin :
    FlutterPlugin,
    ActivityAware,
    MethodChannel.MethodCallHandler,
    EventChannel.StreamHandler {
    private lateinit var clipboard: PhoneClipboard
    private lateinit var methods: MethodChannel
    private lateinit var events: EventChannel
    private var activity: Activity? = null

    private var sink: EventChannel.EventSink? = null
    private var markerFormat = ""
    private var maxAge = Long.MAX_VALUE

    // Getting the focus back counts as a change: the user may have copied something elsewhere.
    private val onFocus = ViewTreeObserver.OnWindowFocusChangeListener { look() }
    private val onClip = ClipboardManager.OnPrimaryClipChangedListener { look() }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        clipboard = PhoneClipboard(binding.applicationContext)
        methods = MethodChannel(binding.binaryMessenger, "clip_platform/methods")
        methods.setMethodCallHandler(this)
        events = EventChannel(binding.binaryMessenger, "clip_platform/events")
        events.setStreamHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
        onCancel(null)
    }

    // Methods

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "snapshot" -> result.success(
                if (activity?.hasWindowFocus() == true) {
                    clipboard.read(call.argument("markerFormat")!!)
                } else {
                    mapOf("error" to "no_focus")
                },
            )
            "writeText" -> write(result) {
                clipboard.write(
                    call.argument("text")!!,
                    call.argument("markerFormat")!!,
                    call.argument("clipId")!!,
                )
            }
            "writeFormats" -> write(result) {
                val formats = call.argument<Map<String, String>>("formats")!!
                clipboard.write(formats["text"] ?: "") {
                    for (name in formats.keys) if (name != "text") putBoolean(name, true)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun write(result: MethodChannel.Result, write: () -> Unit) = try {
        write()
        result.success(null)
    } catch (error: RuntimeException) { // For example, the text was too long for the system.
        result.error("write_failed", error.message, null)
    }

    // Changes

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        val options = arguments as Map<*, *>
        markerFormat = options["markerFormat"] as String
        maxAge = (options["maxAgeMs"] as? Number)?.toLong() ?: Long.MAX_VALUE
        sink = events
        clipboard.manager.addPrimaryClipChangedListener(onClip)
        look()
    }

    override fun onCancel(arguments: Any?) {
        clipboard.manager.removePrimaryClipChangedListener(onClip)
        sink = null
    }

    /** Reports what is on the clipboard, if it is new. */
    private fun look() {
        val sink = sink ?: return
        if (activity?.hasWindowFocus() != true) return
        val copiedAt = clipboard.copiedAt ?: return
        if (copiedAt == PhoneClipboard.lastRead) return
        if (System.currentTimeMillis() - copiedAt > maxAge) return
        sink.success(clipboard.read(markerFormat))
    }

    // The activity

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
        binding.activity.window.decorView.viewTreeObserver.addOnWindowFocusChangeListener(onFocus)
    }

    override fun onDetachedFromActivity() {
        activity?.window?.decorView?.viewTreeObserver?.removeOnWindowFocusChangeListener(onFocus)
        activity = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) =
        onAttachedToActivity(binding)

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()
}
