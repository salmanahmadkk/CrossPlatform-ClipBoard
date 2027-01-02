package io.crossp.clip_app

import android.annotation.SuppressLint
import android.content.Context
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/**
 * The Dart side of the app (lib/src/android). It does the work: it knows the paired devices, and
 * sends and receives.
 *
 * There is one for the whole process, with or without a screen: [SyncService] keeps it running in
 * the background, and [MainActivity] shows its screen. Use it on the main thread only.
 */
@SuppressLint("StaticFieldLeak") // It only holds the application, which lives just as long.
internal object DartSide {
    private var engine: FlutterEngine? = null
    private lateinit var channel: MethodChannel

    /** Calls from before Dart was ready. Null from then on. */
    private var waiting: MutableList<() -> Unit>? = mutableListOf()

    /** Starts it, unless it is running already. */
    fun start(context: Context): FlutterEngine = engine ?: run {
        val app = context.applicationContext
        val engine = FlutterEngine(app).also { engine = it }
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, "io.crossp.clipboard/android")
        engine.plugins.add(AndroidSide(channel))
        engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        engine
    }

    /** Calls Dart, as soon as it is ready. */
    fun call(method: String, argument: Any?, onAnswer: (Any?) -> Unit = {}) {
        val call = {
            channel.invokeMethod(
                method,
                argument,
                object : MethodChannel.Result {
                    override fun success(result: Any?) = onAnswer(result)

                    override fun error(code: String, message: String?, details: Any?) {
                        Log.e(TAG, "$method failed: $code")
                    }

                    override fun notImplemented() {
                        Log.e(TAG, "$method does not exist")
                    }
                },
            )
        }
        waiting?.add(call) ?: call()
    }

    fun onReady() {
        val calls = waiting ?: return
        waiting = null
        for (call in calls) call()
    }

    const val TAG = "ClipBoard"
}
