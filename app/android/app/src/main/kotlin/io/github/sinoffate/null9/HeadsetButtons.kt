package io.github.sinoffate.null9

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.telecom.CallAudioState
import android.telecom.Connection
import android.telecom.ConnectionRequest
import android.telecom.ConnectionService
import android.telecom.DisconnectCause
import android.telecom.PhoneAccount
import android.telecom.PhoneAccountHandle
import android.telecom.TelecomManager
import android.view.KeyEvent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Passes on the button of a headset during a call, also with the screen off. The Dart code
 * decides what a press does, in lib/headset/.
 *
 * Android has two ways, and each works for other headsets, as tests/headset/README.md shows.
 * The call button needs [HeadsetCall], which tells Android that Null9 is in a call. The play
 * button needs a [MediaSession], and arrives there only without such a call.
 */
class HeadsetButtons(private val context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "null9/headset")
    private val main = Handler(Looper.getMainLooper())
    private val audio = context.getSystemService(AudioManager::class.java)
    private var session: MediaSession? = null
    private var isWatching = false

    init {
        channel.setMethodCallHandler(::onCall)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> {
                stop()
                if (call.arguments as Boolean) listenForPlay() else watchForHeadset()
                result.success(null)
            }
            "stop" -> {
                stop()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /** Android would send the sound of a call to the ear piece if there is no headset. */
    private fun watchForHeadset() {
        isWatching = true
        audio.registerAudioDeviceCallback(devices, main)
        follow()
    }

    private val devices = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(added: Array<AudioDeviceInfo>) = follow()

        override fun onAudioDevicesRemoved(removed: Array<AudioDeviceInfo>) = follow()
    }

    private fun follow() {
        if (!isWatching) return
        val hasHeadset = audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
            .any { it.type in HEADSETS }
        if (hasHeadset) HeadsetCall.begin(context, ::press) else HeadsetCall.end()
    }

    private fun listenForPlay() {
        session = MediaSession(context, "null9").apply {
            setCallback(
                object : MediaSession.Callback() {
                    override fun onMediaButtonEvent(intent: Intent): Boolean = onKey(intent)
                },
                main,
            )
            setPlaybackState(
                PlaybackState.Builder()
                    .setActions(PlaybackState.ACTION_PLAY_PAUSE)
                    .setState(PlaybackState.STATE_PLAYING, 0, 1f)
                    .build(),
            )
            isActive = true
        }
    }

    private fun onKey(intent: Intent): Boolean {
        @Suppress("DEPRECATION")
        val key = intent.getParcelableExtra<KeyEvent>(Intent.EXTRA_KEY_EVENT) ?: return false
        val button = when (key.keyCode) {
            KeyEvent.KEYCODE_HEADSETHOOK -> "call"
            KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
            KeyEvent.KEYCODE_MEDIA_PLAY,
            KeyEvent.KEYCODE_MEDIA_PAUSE,
            -> "play"
            else -> return false
        }
        if (isPhoneBusy()) return false
        if (key.action == KeyEvent.ACTION_DOWN && key.repeatCount == 0) press(button) {}
        return true
    }

    /** While the phone rings or is in use, the button belongs to it. */
    private fun isPhoneBusy() = audio.mode == AudioManager.MODE_RINGTONE ||
        audio.mode == AudioManager.MODE_IN_CALL

    /** Calls [onDone] once the Dart code has done what the person chose. */
    private fun press(button: String, onDone: () -> Unit) = channel.invokeMethod(
        "press",
        button,
        object : MethodChannel.Result {
            override fun success(result: Any?) = onDone()

            override fun error(code: String, message: String?, details: Any?) = onDone()

            override fun notImplemented() = onDone()
        },
    )

    private fun stop() {
        if (isWatching) audio.unregisterAudioDeviceCallback(devices)
        isWatching = false
        HeadsetCall.end()
        session?.release()
        session = null
    }

    fun close() = stop()

    private companion object {
        val HEADSETS = setOfNotNull(
            AudioDeviceInfo.TYPE_WIRED_HEADSET,
            AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
            AudioDeviceInfo.TYPE_USB_HEADSET.takeIf { Build.VERSION.SDK_INT >= 26 },
            AudioDeviceInfo.TYPE_BLE_HEADSET.takeIf { Build.VERSION.SDK_INT >= 31 },
        )
    }
}

/**
 * Tells Android that Null9 is in a call, so that it passes on the call button of a headset.
 * Android gets no name and no address: only that there is one. It keeps no list of it.
 */
class HeadsetCall : ConnectionService() {
    override fun onCreateOutgoingConnection(
        account: PhoneAccountHandle?,
        request: ConnectionRequest?,
    ): Connection {
        val onPress = wanted
            ?: return Connection.createFailedConnection(DisconnectCause(DisconnectCause.LOCAL))
        return OneCall(applicationContext, onPress).also { call = it }
    }

    override fun onCreateOutgoingConnectionFailed(
        account: PhoneAccountHandle?,
        request: ConnectionRequest?,
    ) {
        // The person is on the phone. The buttons on the screen still work.
        wanted = null
    }

    private class OneCall(private val context: Context, private val onPress: (String, () -> Unit) -> Unit) :
        Connection() {
        private val main = Handler(Looper.getMainLooper())
        private val audio = context.getSystemService(AudioManager::class.java)
        private var isMuted: Boolean? = null

        init {
            connectionProperties = PROPERTY_SELF_MANAGED
            // Without holding, Android would end this one when the person answers their phone.
            connectionCapabilities = CAPABILITY_HOLD or CAPABILITY_SUPPORT_HOLD
            audioModeIsVoip = true
            setActive()
        }

        /**
         * The short press. The call goes on for Android until Null9 leaves it, so that the
         * next press arrives too.
         */
        override fun onDisconnect() = onPress("call") {}

        override fun onAbort() = onDisconnect()

        /**
         * The long press on a cable, and the mute button in some cars. Android mutes the
         * microphone of the whole phone with it. Null9 has its own, and nobody would hear a
         * person who then unmutes there. So this takes it back, once Null9 has done its part.
         */
        @Deprecated("The replacement needs Android 14")
        override fun onCallAudioStateChanged(state: CallAudioState) {
            val was = isMuted
            isMuted = state.isMuted
            if (was == null || was == state.isMuted) return
            onPress("call") { audio.isMicrophoneMute = false }
        }

        /** The person answered their phone. */
        override fun onHold() {
            setOnHold()
            main.postDelayed(goOn, LOOK_MS)
        }

        override fun onUnhold() = setActive()

        /**
         * Android doesn't say when the other call is over. Going on with this one is not enough,
         * because no press of Bluetooth headphones comes through it any more.
         */
        private val goOn = object : Runnable {
            override fun run() {
                if (state != STATE_HOLDING) return
                val isPhoneBusy = audio.mode == AudioManager.MODE_RINGTONE ||
                    audio.mode == AudioManager.MODE_IN_CALL
                if (isPhoneBusy) {
                    main.postDelayed(this, LOOK_MS)
                } else {
                    end()
                    begin(context, onPress)
                }
            }
        }

        fun finish() {
            main.removeCallbacks(goOn)
            setDisconnected(DisconnectCause(DisconnectCause.LOCAL))
            destroy()
        }
    }

    companion object {
        private const val LOOK_MS = 1000L

        /** Set as long as there should be a call. */
        private var wanted: ((String, () -> Unit) -> Unit)? = null
        private var call: OneCall? = null

        fun begin(context: Context, onPress: (String, () -> Unit) -> Unit) {
            if (Build.VERSION.SDK_INT < 26 || wanted != null) return
            wanted = onPress
            val account = PhoneAccountHandle(ComponentName(context, HeadsetCall::class.java), "calls")
            try {
                val telecom = context.getSystemService(TelecomManager::class.java)
                telecom.registerPhoneAccount(
                    PhoneAccount.builder(account, context.getString(R.string.app))
                        .setCapabilities(PhoneAccount.CAPABILITY_SELF_MANAGED)
                        .build(),
                )
                telecom.placeCall(
                    Uri.fromParts("sip", "call@null9.invalid", null),
                    Bundle().apply {
                        putParcelable(TelecomManager.EXTRA_PHONE_ACCOUNT_HANDLE, account)
                    },
                )
            } catch (_: RuntimeException) {
                // Some devices have no part for calls, such as televisions.
                wanted = null
            }
        }

        fun end() {
            wanted = null
            call?.finish()
            call = null
        }
    }
}
