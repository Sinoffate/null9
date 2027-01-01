package io.github.sinoffate.null9

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.concurrent.thread

/**
 * Repeats the mood of a voice channel, which the Dart code makes, wherever the call is heard.
 * It is no part of the call. One at a time.
 */
class MoodChannel(messenger: BinaryMessenger) {
    private val main = Handler(Looper.getMainLooper())
    private var playing: Loop? = null

    init {
        MethodChannel(messenger, "null9/moods").setMethodCallHandler(::onCall)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "play" -> {
                val sound = call.argument<ByteArray>("sound")
                val volume = call.argument<Double>("volume")
                if (sound == null || sound.isEmpty() || volume == null) {
                    result.error("failed", null, null)
                    return
                }
                playing?.isStopped = true
                val loop = Loop(sound, volume.toFloat())
                playing = loop
                thread(name = "mood") {
                    try {
                        loop.run()
                    } catch (error: RuntimeException) {
                        // No sound system, or one that is busy.
                    }
                    main.post {
                        if (playing === loop) playing = null
                        result.success(null)
                    }
                }
            }
            "volume" -> {
                (call.arguments as? Double)?.let { playing?.volume = it.toFloat() }
                result.success(null)
            }
            "stop" -> {
                playing?.isStopped = true
                playing = null
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private class Loop(private val sound: ByteArray, @Volatile var volume: Float) {
        /** It fades out, and then ends. */
        @Volatile
        var isStopped = false

        fun run() {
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
                .setBufferSizeInBytes(maxOf(least(), PIECE * 4))
                .setTransferMode(AudioTrack.MODE_STREAM)
                .build()
            try {
                var now = 0f
                var at = 0
                track.setVolume(now)
                track.play()
                while (true) {
                    val goal = if (isStopped) 0f else volume
                    if (isStopped && now == 0f) break
                    now += (goal - now).coerceIn(-STEP, STEP)
                    // Android smooths the way there.
                    track.setVolume(now)
                    val length = minOf(PIECE, sound.size - at)
                    // Waits until the phone has room for more.
                    if (track.write(sound, at, length) != length) break
                    at = (at + length) % sound.size
                }
            } finally {
                track.release()
            }
        }

        private fun least() = AudioTrack.getMinBufferSize(
            RATE,
            AudioFormat.CHANNEL_OUT_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
    }

    private companion object {
        /** As in lib/sounds/tones.dart. */
        const val RATE = 48000

        /** In bytes, 50 ms. */
        const val PIECE = RATE / 20 * 2

        /** How much the volume changes in one piece. From silence to all of it takes 0.8 s. */
        const val STEP = 1f / 16
    }
}
