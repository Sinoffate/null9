package io.github.sinoffate.null9

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Plays the sounds that the Dart code makes or loads, as part of the call. One at a time, but
 * nothing ends or replaces one that has to be heard to its end.
 */
class ToneChannel(messenger: BinaryMessenger) {
    private val main = Handler(Looper.getMainLooper())

    /** Ends the sound that is playing and answers the Dart code. */
    private var finish: Runnable? = null

    init {
        MethodChannel(messenger, "null9/tones").setMethodCallHandler(::onCall)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        val samples = call.arguments as? ByteArray
        when {
            call.method == "stop" -> {
                end()
                result.success(null)
            }
            call.method == "play" && samples != null -> {
                end()
                play(samples, result, canEnd = true)
            }
            call.method == "playToEnd" && samples != null ->
                play(samples, result, canEnd = false)
            else -> result.notImplemented()
        }
    }

    private fun end() {
        finish?.let {
            main.removeCallbacks(it)
            it.run()
        }
    }

    private fun play(samples: ByteArray, result: MethodChannel.Result, canEnd: Boolean) {
        val track = try {
            start(samples)
        } catch (error: RuntimeException) {
            // No sound system, or one that is busy.
            result.error("failed", null, null)
            return
        }
        val done = Runnable {
            if (canEnd) finish = null
            track.release()
            result.success(null)
        }
        if (canEnd) finish = done
        main.postDelayed(done, samples.size * 1000L / (RATE * BYTES) + LATENCY)
    }

    private fun start(samples: ByteArray): AudioTrack {
        val track = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build(),
            )
            .setAudioFormat(
                AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setSampleRate(RATE)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                    .build(),
            )
            .setBufferSizeInBytes(samples.size)
            .setTransferMode(AudioTrack.MODE_STATIC)
            .build()
        try {
            check(track.write(samples, 0, samples.size) == samples.size)
            track.play()
        } catch (error: RuntimeException) {
            track.release()
            throw error
        }
        return track
    }

    private companion object {
        /** As in lib/sounds/tones.dart. */
        const val RATE = 48000
        const val BYTES = 2

        /** In milliseconds. Until the last sample has left the speaker. */
        const val LATENCY = 200L
    }
}
