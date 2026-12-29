package io.github.sinoffate.null9

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.PowerManager
import android.os.SystemClock
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Knows how long the screen has been off, for the away channel. It looks at nothing else that
 * the person does, and only hands out a length of time, which is never logged or saved.
 */
class ScreenOffTime(private val context: Context, messenger: BinaryMessenger) {
    private val power = context.getSystemService(PowerManager::class.java)

    /** Null while the screen is on, and until it went off in this run of the app. */
    private var offSince: Long? = null

    private val onScreen = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            offSince = if (intent.action == Intent.ACTION_SCREEN_OFF) {
                SystemClock.elapsedRealtime()
            } else {
                null
            }
        }
    }

    init {
        MethodChannel(messenger, "null9/screen").setMethodCallHandler { call, result ->
            when (call.method) {
                // Android can be late to say that the screen is on.
                "offTime" -> result.success(
                    offSince?.takeUnless { power.isInteractive }
                        ?.let { SystemClock.elapsedRealtime() - it },
                )
                else -> result.notImplemented()
            }
        }
        // Only Android itself can send these.
        context.registerReceiver(
            onScreen,
            IntentFilter().apply {
                addAction(Intent.ACTION_SCREEN_OFF)
                addAction(Intent.ACTION_SCREEN_ON)
            },
        )
    }

    fun close() = context.unregisterReceiver(onScreen)
}
