package io.github.sinoffate.null9

import android.content.ContentProvider
import android.content.ContentValues
import android.net.Uri
import android.os.Handler
import android.os.Looper
import com.cloudwebrtc.webrtc.FlutterWebRTCPlugin
import com.cloudwebrtc.webrtc.audio.AudioProcessingAdapter.ExternalAudioFrameProcessing
import io.flutter.plugin.common.MethodChannel
import org.webrtc.audio.JavaAudioDeviceModule.AudioSamples
import org.webrtc.audio.JavaAudioDeviceModule.PlaybackSamplesReadyCallback
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.sin

/**
 * For integration_test/placed_voice_test.dart: puts a tone in place of the microphone, and
 * measures it in what the phone plays. Only debug builds have this. Android starts a provider
 * with the app, so nothing else has to know about it.
 */
class HeardSound : ContentProvider() {
    private val main = Handler(Looper.getMainLooper())

    override fun onCreate(): Boolean {
        main.post {
            val messenger = AppEngine.get(context!!).dartExecutor.binaryMessenger
            MethodChannel(messenger, "null9/test/heard").setMethodCallHandler { call, result ->
                val kit = FlutterWebRTCPlugin.sharedSingleton!!
                when (call.method) {
                    "sendTone" -> {
                        kit.audioProcessingController.capturePostProcessing.addProcessor(Tone)
                        result.success(null)
                    }
                    "hear" -> Ear(kit) { heard -> main.post { result.success(heard) } }
                    else -> result.notImplemented()
                }
            }
        }
        return true
    }

    private object Tone : ExternalAudioFrameProcessing {
        private var at = 0L

        override fun initialize(sampleRateHz: Int, numChannels: Int) {}

        override fun reset(newRate: Int) {}

        /** The buffer holds 10 ms. */
        override fun process(numBands: Int, numFrames: Int, buffer: ByteBuffer) {
            val sound = buffer.order(ByteOrder.nativeOrder()).asFloatBuffer()
            for (i in 0 until sound.limit()) {
                sound.put(i, (8000 * sin(2 * PI * HERTZ * at++ / (100.0 * sound.limit()))).toFloat())
            }
        }
    }

    /** Listens for a second: the channels, and the tone in the left and the right one. */
    private class Ear(kit: FlutterWebRTCPlugin, private val done: (List<Double>) -> Unit) :
        PlaybackSamplesReadyCallback {
        private val player = FlutterWebRTCPlugin::class.java.getDeclaredField("methodCallHandler")
            .apply { isAccessible = true }.get(kit).let {
                it.javaClass.getField("playbackSamplesReadyCallbackAdapter").apply {
                    isAccessible = true
                }.get(it) as com.cloudwebrtc.webrtc.audio.PlaybackSamplesReadyCallbackAdapter
            }
        private val sums = DoubleArray(4)
        private var frames = 0
        private var isDone = false

        init {
            player.addCallback(this)
        }

        override fun onWebRtcAudioTrackSamplesReady(samples: AudioSamples) {
            if (isDone) return
            val channels = samples.channelCount
            val sound = ByteBuffer.wrap(samples.data).order(ByteOrder.nativeOrder()).asShortBuffer()
            for (i in 0 until sound.limit() / channels) {
                val turn = 2 * PI * HERTZ * frames++ / samples.sampleRate
                for (side in 0..1) {
                    val value = sound.get(i * channels + side % channels)
                    sums[2 * side] += value * cos(turn)
                    sums[2 * side + 1] += value * sin(turn)
                }
            }
            if (frames < samples.sampleRate) return
            isDone = true
            val heard = (0..1).map { 2 * hypot(sums[2 * it], sums[2 * it + 1]) / frames }
            // Not from in here, where the kit goes through its callbacks.
            Handler(Looper.getMainLooper()).post { player.removeCallback(this) }
            done(listOf(channels.toDouble()) + heard)
        }
    }

    override fun query(
        uri: Uri, columns: Array<String>?, where: String?, values: Array<String>?, order: String?,
    ) = null

    override fun getType(uri: Uri) = null

    override fun insert(uri: Uri, values: ContentValues?) = null

    override fun delete(uri: Uri, where: String?, values: Array<String>?) = 0

    override fun update(
        uri: Uri, values: ContentValues?, where: String?, arguments: Array<String>?,
    ) = 0

    private companion object {
        const val HERTZ = 1500
    }
}
