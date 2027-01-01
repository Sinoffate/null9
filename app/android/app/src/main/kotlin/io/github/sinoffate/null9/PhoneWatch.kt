package io.github.sinoffate.null9

import android.content.Context
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Whether the phone rings or is in use. Android tells that to every app by the way it plays
 * sound now, without a permission and without who calls. A phone that rings without a sound
 * only counts once the person answers.
 */
fun AudioManager.isPhoneBusy() =
    mode == AudioManager.MODE_RINGTONE || mode == AudioManager.MODE_IN_CALL

/**
 * Says when the phone rings, and when it is free again. The Dart code decides what that does
 * to a call, in lib/phone_call/. Nothing about it is kept or logged.
 */
class PhoneWatch(context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "null9/phone")
    private val main = Handler(Looper.getMainLooper())
    private val audio = context.getSystemService(AudioManager::class.java)
    private var isWatching = false
    private var wasBusy = false
    private var isSettling = false
    private var headphones: Headphones? = null

    /** From Android 12. Before that, [lookAgain] asks. */
    private val onMode = if (Build.VERSION.SDK_INT >= 31) {
        AudioManager.OnModeChangedListener { look() }
    } else {
        null
    }

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    start()
                    result.success(null)
                }
                "stop" -> {
                    stop()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun start() {
        if (isWatching) return
        isWatching = true
        if (Build.VERSION.SDK_INT >= 31) {
            audio.addOnModeChangedListener({ main.post(it) }, onMode!!)
            look()
        } else {
            lookAgain.run()
        }
    }

    private fun stop() {
        if (!isWatching) return
        isWatching = false
        if (Build.VERSION.SDK_INT >= 31) audio.removeOnModeChangedListener(onMode!!)
        main.removeCallbacks(lookAgain)
        main.removeCallbacks(free)
        wasBusy = false
        isSettling = false
        headphones = null
    }

    private val lookAgain = object : Runnable {
        override fun run() {
            look()
            main.postDelayed(this, LOOK_MS)
        }
    }

    private fun look() {
        if (!isWatching) return
        if (!audio.isPhoneBusy()) {
            // Between ringing and talking, some phones are free for a moment.
            if (wasBusy && !isSettling) main.postDelayed(free, SETTLE_MS)
            isSettling = wasBusy
            return
        }
        main.removeCallbacks(free)
        isSettling = false
        if (wasBusy) return
        wasBusy = true
        headphones = Headphones.inUse(audio)
        channel.invokeMethod("busy", true)
    }

    private val free = Runnable {
        wasBusy = false
        isSettling = false
        headphones?.useAgain(audio)
        headphones = null
        channel.invokeMethod("busy", false)
    }

    fun close() = stop()

    /** Where the sound of the call was before the phone rang. */
    private class Headphones(private val device: AudioDeviceInfo?) {
        /** Android mostly goes back to them by itself. */
        fun useAgain(audio: AudioManager) {
            try {
                if (Build.VERSION.SDK_INT >= 31) {
                    val isThere = audio.availableCommunicationDevices.any { it.id == device!!.id }
                    if (isThere && audio.communicationDevice?.id != device!!.id) {
                        audio.setCommunicationDevice(device)
                    }
                } else if (!audio.isBluetoothScoOn) {
                    @Suppress("DEPRECATION")
                    audio.startBluetoothSco()
                    audio.isBluetoothScoOn = true
                }
            } catch (_: RuntimeException) {
                // They are gone. The call goes on with what Android picked.
            }
        }

        companion object {
            fun inUse(audio: AudioManager): Headphones? = if (Build.VERSION.SDK_INT >= 31) {
                audio.communicationDevice?.let(::Headphones)
            } else {
                // Those with a cable need nothing.
                Headphones(null).takeIf { audio.isBluetoothScoOn }
            }
        }
    }

    private companion object {
        const val LOOK_MS = 200L
        const val SETTLE_MS = 400L
    }
}
