package io.github.sinoffate.null9

import android.os.Handler
import android.os.Looper
import com.cloudwebrtc.webrtc.FlutterWebRTCPlugin
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.webrtc.PeerConnection
import org.webrtc.PeerConnection.AdapterType
import org.webrtc.PeerConnection.RTCConfiguration

/**
 * Has calls send over the network that the phone uses now.
 *
 * WebRTC likes Wi-Fi better than mobile data. Once the Wi-Fi is gone it goes on sending there
 * for 3.5 seconds, although mobile data works. It has a setting for what it likes best, and one
 * for how soon it gives up a way that no longer answers, but flutter_webrtc 1.8.0 doesn't hand
 * them on and keeps its connections to itself. Their names are kept when the app is made
 * smaller, by flutter_webrtc's own rules.
 *
 * What it keeps are the settings from when the connection was made. So this puts those back in
 * place of any that came later, such as other addresses of the server for relaying. With Null9's
 * own settings they stay the same. Take the later ones over here if they ever change.
 */
class CallNetwork(messenger: BinaryMessenger) {
    private val later = Handler(Looper.getMainLooper())
    private val calmDown = Runnable { set { giveUpAfter(null) } }

    init {
        MethodChannel(messenger, "null9/call_network").setMethodCallHandler { call, result ->
            when (call.method) {
                "prefer" -> {
                    val kind = KINDS[call.arguments as? String] ?: AdapterType.UNKNOWN
                    set {
                        networkPreference = kind
                        giveUpAfter(SOON_MS)
                    }
                    // A slow answer would be taken for none, so only while it moves.
                    later.removeCallbacks(calmDown)
                    later.postDelayed(calmDown, MOVE_MS)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun RTCConfiguration.giveUpAfter(ms: Int?) {
        iceUnwritableTimeMs = ms
        iceUnwritableMinChecks = if (ms == null) null else 2
    }

    /** Changes every connection. Without this it takes longer, and still works. */
    private fun set(change: RTCConfiguration.() -> Unit) {
        try {
            val calls = part(checkNotNull(FlutterWebRTCPlugin.sharedSingleton), "methodCallHandler")
            val observers = part(calls, "mPeerConnectionObservers") as Map<*, *>
            for (observer in observers.values.filterNotNull()) {
                val connection = part(observer, "peerConnection") as PeerConnection
                val configuration = part(observer, "configuration") as RTCConfiguration
                configuration.change()
                connection.setConfiguration(configuration)
            }
        } catch (_: ReflectiveOperationException) {
        } catch (_: IllegalStateException) {
            // The connection or the plugin is closed.
        }
    }

    private fun part(owner: Any, name: String): Any =
        owner.javaClass.getDeclaredField(name).apply { isAccessible = true }.get(owner)!!

    private companion object {
        const val SOON_MS = 500
        const val MOVE_MS = 10_000L

        val KINDS = mapOf(
            "wifi" to AdapterType.WIFI,
            "mobile" to AdapterType.CELLULAR,
            "ethernet" to AdapterType.ETHERNET,
        )
    }
}
