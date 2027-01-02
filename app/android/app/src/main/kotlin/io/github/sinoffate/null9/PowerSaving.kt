package io.github.sinoffate.null9

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.PowerManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel

/** Says whether the phone saves power, so that nothing moves only for its looks meanwhile. */
class PowerSaving(private val context: Context, messenger: BinaryMessenger) :
    EventChannel.StreamHandler {
    private val power = context.getSystemService(PowerManager::class.java)
    private var onChange: BroadcastReceiver? = null

    init {
        EventChannel(messenger, "null9/power_saving").setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        close()
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                events.success(power.isPowerSaveMode)
            }
        }
        // Only Android itself can send this.
        context.registerReceiver(
            receiver,
            IntentFilter(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED),
        )
        onChange = receiver
        events.success(power.isPowerSaveMode)
    }

    override fun onCancel(arguments: Any?) = close()

    fun close() {
        onChange?.let(context::unregisterReceiver)
        onChange = null
    }
}
