package io.github.sinoffate.null9

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import android.os.SystemClock
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Says how full the battery is, for what a call took from it. Android tells that to every app
 * without a permission. Nothing of it is kept or logged. The Dart code is in lib/call_battery/.
 */
class BatteryWatch(private val context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "null9/battery")
    private var isWatching = false

    /** Only Android itself can send these. */
    private val onPlug = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            // The state of the battery can still be from before the charger came or went.
            val isPluggedIn = intent.action == Intent.ACTION_POWER_CONNECTED
            read(isPluggedIn)?.let { channel.invokeMethod("plug", it) }
        }
    }

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    start()
                    result.success(null)
                }
                "stop" -> {
                    close()
                    result.success(null)
                }
                "read" -> result.success(read())
                else -> result.notImplemented()
            }
        }
    }

    private fun start() {
        if (isWatching) return
        isWatching = true
        context.registerReceiver(
            onPlug,
            IntentFilter().apply {
                addAction(Intent.ACTION_POWER_CONNECTED)
                addAction(Intent.ACTION_POWER_DISCONNECTED)
            },
        )
    }

    /** Null on a device without a battery. */
    private fun read(isPluggedIn: Boolean? = null): Map<String, Any>? {
        // Without a receiver, this only looks at what Android said last.
        val state = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
            ?: return null
        val level = state.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
        val scale = state.getIntExtra(BatteryManager.EXTRA_SCALE, -1)
        if (level < 0 || scale <= 0) return null
        if (!state.getBooleanExtra(BatteryManager.EXTRA_PRESENT, true)) return null
        return mapOf(
            "percent" to level * 100 / scale,
            "isPluggedIn" to
                (isPluggedIn ?: (state.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) != 0)),
            "at" to SystemClock.elapsedRealtime(),
        )
    }

    fun close() {
        if (!isWatching) return
        isWatching = false
        context.unregisterReceiver(onPlug)
    }
}
