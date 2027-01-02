package io.github.sinoffate.null9

import android.content.Context
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build
import com.cloudwebrtc.webrtc.FlutterWebRTCPlugin
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.webrtc.AudioTrack
import org.webrtc.AudioTrackSink
import java.nio.ByteBuffer

/**
 * Plays voices from the side where this person put them. placed_voice.h changes the sound, as on
 * a desktop, after decryption and only on this phone.
 *
 * The other half is `PlacedTracks` in the Dart code.
 */
class PlacedVoices(private val context: Context, messenger: BinaryMessenger) {
    private class Placed(val track: AudioTrack, val sink: PlacedSink)

    private val placed = mutableMapOf<String, Placed>()

    init {
        MethodChannel(messenger, "null9/places").setMethodCallHandler(::onCall)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "playInStereo" -> result.success(playInStereo())
            "channels" -> result.success(channels())
            "null9PlaceTrack" -> {
                val channels = place(call.argument("trackId")!!, call.argument("degrees"))
                if (channels == null) {
                    result.error("gone", "No such track", null)
                } else {
                    result.success(channels)
                }
            }
            "null9ForgetPlace" -> {
                forget(call.argument("trackId")!!)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /**
     * Has calls played in two channels. WebRTC reads this once, when the app first uses it, so
     * the answer is whether that was or still is in time. See build.gradle.kts.
     */
    private fun playInStereo(): Boolean {
        if (FlutterWebRTCPlugin.sharedSingleton?.peerConnectionFactory == null) {
            System.setProperty(STEREO, "true")
        }
        return java.lang.Boolean.getBoolean(STEREO)
    }

    /** How many channels the voice came with, 0 while that is not known, and null if it is gone. */
    private fun place(id: String, degrees: Double?): Int? {
        val track = FlutterWebRTCPlugin.sharedSingleton?.getRemoteTrack(id) as? AudioTrack
        // A new track can have the name of one that is gone.
        if (track == null || placed[id]?.track !== track) forget(id)
        if (track == null) return null
        val known = placed[id] ?: try {
            val sink = PlacedSink()
            track.addSink(sink)
            Placed(track, sink).also { placed[id] = it }
        } catch (_: IllegalStateException) {
            // WebRTC let go of it.
            return null
        }
        known.sink.place(degrees)
        return known.sink.channels
    }

    private fun forget(id: String) {
        val (track, sink) = placed.remove(id)?.let { it.track to it.sink } ?: return
        try {
            track.removeSink(sink)
        } catch (_: IllegalStateException) {
            // It lost its sinks when WebRTC let go of it.
        }
        sink.close()
    }

    /** How many channels people hear the call in now, or 0 if that is not clear. */
    private fun channels(): Int {
        val audio = context.getSystemService(AudioManager::class.java)
        if (audio.mode != AudioManager.MODE_IN_COMMUNICATION) return 0
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            return when (audio.communicationDevice?.type) {
                null -> 0
                in ONE_CHANNEL -> 1
                else -> 2
            }
        }
        @Suppress("DEPRECATION")
        if (audio.isBluetoothScoOn) return 1
        @Suppress("DEPRECATION")
        if (audio.isSpeakerphoneOn) return 2
        val outputs = audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).map { it.type }
        // Then the call plays at the ear, unless something is plugged in.
        return if (outputs.any { it in PLUGGED_IN }) 2 else 1
    }

    fun close() = placed.keys.toList().forEach(::forget)

    private companion object {
        const val STEREO = "null9.stereo"

        /** Bluetooth headsets have one while their microphone is in use, but not with LE Audio. */
        val ONE_CHANNEL = setOf(
            AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
            AudioDeviceInfo.TYPE_BUILTIN_EARPIECE,
        )

        val PLUGGED_IN = setOf(
            AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
            AudioDeviceInfo.TYPE_WIRED_HEADSET,
            AudioDeviceInfo.TYPE_USB_HEADSET,
            AudioDeviceInfo.TYPE_USB_DEVICE,
        )
    }
}

/** Changes one voice. WebRTC hands over its own memory, and plays what is in it afterwards. */
private class PlacedSink : AudioTrackSink {
    private var voice = make()

    /** 0 until there was sound. */
    @Volatile
    var channels = 0
        private set

    @Synchronized
    fun place(degrees: Double?) {
        if (voice != 0L) place(voice, degrees?.toFloat() ?: Float.NaN)
    }

    /** On WebRTC's own thread for sound. */
    @Synchronized
    override fun onData(
        sound: ByteBuffer,
        bits: Int,
        rate: Int,
        channels: Int,
        frames: Int,
        time: Long,
    ) {
        this.channels = channels
        if (voice != 0L && bits == 16 && channels == 2) change(voice, sound, frames, rate)
    }

    @Synchronized
    fun close() {
        free(voice)
        voice = 0
    }

    private external fun make(): Long

    private external fun free(voice: Long)

    /** Leaves the voice as it is when the degrees are not a number. */
    private external fun place(voice: Long, degrees: Float)

    private external fun change(voice: Long, sound: ByteBuffer, frames: Int, rate: Int)

    private companion object {
        init {
            System.loadLibrary("null9_places")
        }
    }
}
