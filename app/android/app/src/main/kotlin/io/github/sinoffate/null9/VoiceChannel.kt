package io.github.sinoffate.null9

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * Plays a voice message that the Dart code hands over piece by piece, wherever the phone plays
 * music. One at a time. It is no part of a call.
 */
class VoiceChannel(messenger: BinaryMessenger) {
    private val main = Handler(Looper.getMainLooper())

    /** Writing waits until the phone has room. Everything about [track] happens here. */
    private val worker = Executors.newSingleThreadExecutor()
    private var track: AudioTrack? = null

    init {
        MethodChannel(messenger, "null9/voice_messages").setMethodCallHandler(::onCall)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        val arguments = call.arguments
        when {
            call.method == "open" && arguments is Int -> answer(result) { open(arguments) }
            call.method == "write" && arguments is ByteArray -> answer(result) { write(arguments) }
            call.method == "close" && arguments is Boolean -> answer(result) { close(arguments) }
            else -> result.notImplemented()
        }
    }

    private fun answer(result: MethodChannel.Result, work: () -> Unit) {
        worker.execute {
            val isFine = try {
                work()
                true
            } catch (error: RuntimeException) {
                // No sound system, or one that is busy.
                false
            }
            main.post { if (isFine) result.success(null) else result.error("failed", null, null) }
        }
    }

    private fun open(rate: Int) {
        close(false)
        val shape = AudioFormat.Builder()
            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
            .setSampleRate(rate)
            .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
            .build()
        val least = AudioTrack.getMinBufferSize(
            rate,
            AudioFormat.CHANNEL_OUT_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
        track = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build(),
            )
            .setAudioFormat(shape)
            // As far ahead as lib/voice_messages/voice_output.dart says.
            .setBufferSizeInBytes(maxOf(least, rate * BYTES / 5))
            .setTransferMode(AudioTrack.MODE_STREAM)
            .build()
            .also { it.play() }
    }

    private fun write(sound: ByteArray) {
        check(track?.write(sound, 0, sound.size) == sound.size)
    }

    /** With [playsRest], what was written already is heard first. */
    private fun close(playsRest: Boolean) {
        val old = track ?: return
        track = null
        try {
            if (playsRest) {
                // In this mode, it plays the rest.
                old.stop()
                Thread.sleep(LATENCY + old.bufferSizeInFrames * 1000L / old.sampleRate)
            } else {
                old.pause()
                old.flush()
            }
        } finally {
            old.release()
        }
    }

    private companion object {
        const val BYTES = 2

        /** In milliseconds. Until the last sample has left the speaker. */
        const val LATENCY = 100L
    }
}
