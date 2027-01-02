package io.github.sinoffate.null9

import android.content.Intent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Tells `lib/start/start_channel.dart` that the person opened the app from the home screen
 * or the list of apps. Notifications and links have other intents. Any app can send this
 * one, which at most leads to a call that the person chose, where they are muted, or back to
 * the call that an update cut off in the last minutes.
 */
class StartChannel(messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "null9/start")

    fun onIntent(intent: Intent) {
        if (intent.action != Intent.ACTION_MAIN) return
        if (intent.hasCategory(Intent.CATEGORY_LAUNCHER)) channel.invokeMethod("started", null)
    }
}
