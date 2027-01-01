package io.github.sinoffate.null9

import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.PowerManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Connects [VoiceWidgets] with the Dart code, `lib/voice_widgets/widget_system.dart`. */
class WidgetChannel(private val context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "null9/widgets")
    private val power = context.getSystemService(PowerManager::class.java)
    private val keyguard = context.getSystemService(KeyguardManager::class.java)
    private var isInUse = false

    /** What to tell the Dart code once it listens. Null from then on. */
    private var waiting: MutableList<() -> Unit>? = mutableListOf()

    private val onScreen = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) =
            look(isOff = intent.action == Intent.ACTION_SCREEN_OFF)
    }

    init {
        channel.setMethodCallHandler(::onCall)
        // Only Android itself can send these.
        context.registerReceiver(
            onScreen,
            IntentFilter().apply {
                addAction(Intent.ACTION_SCREEN_OFF)
                addAction(Intent.ACTION_SCREEN_ON)
                addAction(Intent.ACTION_USER_PRESENT)
            },
        )
    }

    fun close() = context.unregisterReceiver(onScreen)

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> {
                val before = waiting ?: mutableListOf()
                waiting = null
                placed()
                look(isOff = false)
                before.forEach { it() }
            }
            "offer" -> VoiceWidgets.offer(context, call.arguments<Boolean>()!!)
            "show" -> VoiceWidgets.show(context, call.arguments<Map<String, Any?>>()!!)
            else -> return result.notImplemented()
        }
        result.success(null)
    }

    fun placed() = tell("placed", VoiceWidgets.all(context))

    /** A widget is only in sight while the phone is on and unlocked. */
    private fun look(isOff: Boolean) {
        val now = !isOff && power.isInteractive && !keyguard.isKeyguardLocked
        if (now == isInUse) return
        isInUse = now
        // The time may have come while the phone slept.
        if (now) VoiceWidgets.draw(context)
        tell("inUse", now)
    }

    fun tell(method: String, arguments: Any?, onAnswer: ((Any?) -> Unit)? = null) {
        val send = {
            channel.invokeMethod(
                method,
                arguments,
                object : MethodChannel.Result {
                    override fun success(result: Any?) {
                        onAnswer?.invoke(result)
                    }

                    override fun error(code: String, message: String?, details: Any?) {
                        onAnswer?.invoke(null)
                    }

                    override fun notImplemented() {
                        onAnswer?.invoke(null)
                    }
                },
            )
        }
        waiting?.add(send) ?: send()
    }
}
