package io.crossp.clip_app

import android.content.Context
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

/** Shows the screen of the [DartSide]. */
class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        SyncService.startIfPaired(this) // If Android or the user has stopped it.
    }

    override fun provideFlutterEngine(context: Context): FlutterEngine = DartSide.start(context)
}
