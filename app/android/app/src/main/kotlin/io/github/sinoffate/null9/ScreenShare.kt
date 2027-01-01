package io.github.sinoffate.null9

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Point
import android.hardware.display.DisplayManager
import android.media.projection.MediaProjection
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.view.Display
import com.cloudwebrtc.webrtc.FlutterWebRTCPlugin
import com.cloudwebrtc.webrtc.utils.EglUtils
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.UUID
import org.webrtc.CapturerObserver
import org.webrtc.ScreenCapturerAndroid
import org.webrtc.SurfaceTextureHelper
import org.webrtc.VideoFrame
import org.webrtc.VideoSource

/**
 * Captures the screen, or one app, for a share. Android asks the person each time, and shows
 * its own sign meanwhile. Nothing is kept: the picture goes to WebRTC and nowhere else.
 *
 * Everything here runs on the main thread. WebRTC's capturer would lock up otherwise, when
 * its own thread changes the size while the main thread stops it.
 */
class ScreenShare(private val context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "null9/share")
    private val main = Handler(Looper.getMainLooper())
    private var isStarting = false
    private var isClosed = false
    private var now: Capture? = null

    init {
        channel.setMethodCallHandler(::onCall)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> start(call.arguments as String, result)
            "stop" -> {
                // An older one may have ended already.
                if (now?.trackId == call.arguments) stop()
                result.success(null)
            }
            "useMicrophone" -> {
                BackgroundService.useMicrophone(context, call.arguments as Boolean)
                result.success(null)
            }
            // Some phones offer it since Android 14 already, but nothing tells the app which.
            "canBeOneApp" -> result.success(
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM,
            )
            else -> result.notImplemented()
        }
    }

    /** Answers with the id of the track, or with null if the person does not want to. */
    private fun start(streamId: String, result: MethodChannel.Result) {
        if (isStarting || now != null || AppEngine.screen == null) {
            return result.error("busy", "The screen can't be shared now", null)
        }
        isStarting = true
        BackgroundService.prepareShare(context) { ask(streamId, result) }
    }

    private fun ask(streamId: String, result: MethodChannel.Result) {
        val onAnswer = fun(permission: Intent?) {
            if (permission == null || isClosed) {
                isStarting = false
                BackgroundService.releaseShare()
                if (!isClosed) result.success(null)
                return
            }
            // Android wants to see the service first, and allows it only after the question.
            BackgroundService.holdShare(context) { runs ->
                isStarting = false
                if (isClosed) return@holdShare BackgroundService.releaseShare()
                val made = if (runs) capture(permission, streamId) else null
                now = made
                if (made == null) {
                    BackgroundService.releaseShare()
                    result.error("failed", "The screen could not be captured", null)
                } else {
                    result.success(made.trackId)
                }
            }
        }
        // It can have gone while the service started.
        AppEngine.screen?.askToCapture(onAnswer) ?: onAnswer(null)
    }

    private fun capture(permission: Intent, streamId: String): Capture? {
        val made = Capture(permission)
        return try {
            made.start(streamId)
            made
        } catch (_: RuntimeException) {
            made.stop()
            null
        }
    }

    /** For the button in the notification. */
    fun onPersonStops() = end("person")

    private fun end(why: String) {
        val trackId = now?.trackId ?: return
        stop()
        channel.invokeMethod("ended", mapOf("track" to trackId, "why" to why))
    }

    private fun stop() {
        now?.stop()
        now = null
        BackgroundService.releaseShare()
    }

    /** The app ends, and nothing may go on without it. */
    fun close() {
        isClosed = true
        if (now != null) stop()
    }

    private inner class Capture(permission: Intent) {
        val trackId = UUID.randomUUID().toString()
        private val displays = context.getSystemService(DisplayManager::class.java)
        private var source: VideoSource? = null
        private var helper: SurfaceTextureHelper? = null
        private var isCapturing = false
        private var isListening = false
        private var size = Point()

        /** When the last picture came. Another thread sets it. */
        @Volatile
        private var lastPicture = SystemClock.elapsedRealtime()

        /**
         * Android sends a picture only when something on the screen changes. The first ones
         * come before anyone may see them, so a share of a still screen would stay empty, and
         * someone who starts watching later would wait for the next change. WebRTC also drops
         * a picture that comes before it listens, and that can be the only one.
         */
        private val repeat = object : Runnable {
            override fun run() {
                val isStill = SystemClock.elapsedRealtime() - lastPicture >= STILL_MS
                if (isStill) helper?.forceFrame()
                main.postDelayed(this, STILL_MS)
            }
        }

        // Both of these are told on another thread.
        private val capturer = ScreenCapturerAndroid(
            permission,
            object : MediaProjection.Callback() {
                override fun onStop() {
                    main.post {
                        // Newer versions of Android stop by themselves once the phone locks.
                        val isOff = !context.getSystemService(PowerManager::class.java)
                            .isInteractive
                        if (now === this@Capture) end(if (isOff) "screenOff" else "system")
                    }
                }

                // Only Android 14 and newer say this, also when the phone is turned.
                override fun onCapturedContentResize(width: Int, height: Int) {
                    main.post { fit(Point(width, height)) }
                }
            },
        )

        private val onTurned = object : DisplayManager.DisplayListener {
            override fun onDisplayAdded(id: Int) {}

            override fun onDisplayRemoved(id: Int) {}

            override fun onDisplayChanged(id: Int) {
                if (id == Display.DEFAULT_DISPLAY) fit(screenSize())
            }
        }

        /** So that nobody watches what comes up on a locked phone. */
        private val onScreenOff = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                if (now === this@Capture) end("screenOff")
            }
        }

        fun start(streamId: String) {
            val media = checkNotNull(FlutterWebRTCPlugin.sharedSingleton)
            val stream = checkNotNull(media.getStreamForId(streamId, ""))
            val factory = checkNotNull(media.peerConnectionFactory)
            val madeSource = factory.createVideoSource(true).also { source = it }
            val madeHelper = checkNotNull(
                SurfaceTextureHelper.create("null9-share", EglUtils.getRootEglBaseContext()),
            ).also { helper = it }
            val pictures = madeSource.capturerObserver
            capturer.initialize(
                madeHelper,
                context,
                object : CapturerObserver by pictures {
                    private var lastTime = 0L

                    override fun onFrameCaptured(picture: VideoFrame) {
                        lastPicture = SystemClock.elapsedRealtime()
                        // One that is sent again has its old time, and WebRTC would drop it
                        // as too early. Android's own times are from the same clock.
                        val isAgain = picture.timestampNs == lastTime
                        lastTime = picture.timestampNs
                        pictures.onFrameCaptured(
                            if (isAgain) {
                                VideoFrame(picture.buffer, picture.rotation, System.nanoTime())
                            } else {
                                picture
                            },
                        )
                    }
                },
            )
            size = screenSize()
            isCapturing = true
            capturer.startCapture(size.x, size.y, 0)
            main.postDelayed(repeat, STILL_MS)
            val track = factory.createVideoTrack(trackId, madeSource)
            // The Dart code opens it once the share may be seen.
            track.setEnabled(false)
            stream.addTrack(track)
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                displays.registerDisplayListener(onTurned, main)
            }
            // Only Android itself can send this.
            context.registerReceiver(onScreenOff, IntentFilter(Intent.ACTION_SCREEN_OFF))
            isListening = true
        }

        private fun fit(wanted: Point) {
            if (!isCapturing || wanted == size || wanted.x <= 0 || wanted.y <= 0) return
            size = wanted
            capturer.changeCaptureFormat(size.x, size.y, 0)
        }

        private fun screenSize() = Point().also {
            @Suppress("DEPRECATION")
            displays.getDisplay(Display.DEFAULT_DISPLAY).getRealSize(it)
        }

        fun stop() {
            main.removeCallbacks(repeat)
            if (isListening) {
                isListening = false
                displays.unregisterDisplayListener(onTurned)
                context.unregisterReceiver(onScreenOff)
            }
            if (isCapturing) {
                isCapturing = false
                capturer.stopCapture()
            }
            capturer.dispose()
            helper?.dispose()
            helper = null
            source?.dispose()
            source = null
        }
    }

    private companion object {
        /** How long a still screen goes without a new picture. */
        const val STILL_MS = 500L
    }
}
