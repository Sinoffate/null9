package io.github.sinoffate.null9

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
 * for 3.5 seconds, although mobile data works. It has a setting for what it likes best, but
 * flutter_webrtc 1.8.0 doesn't hand it on and keeps its connections to itself. Their names are
 * kept when the app is made smaller, by flutter_webrtc's own rules.
 */
class CallNetwork(messenger: BinaryMessenger) {
    init {
        MethodChannel(messenger, "null9/call_network").setMethodCallHandler { call, result ->
            when (call.method) {
                "prefer" -> result.success(
                    prefer(
                        KINDS[call.argument<String>("kind")],
                        call.argument<Int>("receiving"),
                        call.argument<Int>("unwritable"),
                    ),
                )
                else -> result.notImplemented()
            }
        }
    }

    /** How many connections took it. */
    private fun prefer(kind: AdapterType?, receiving: Int?, unwritable: Int?): Int = try {
        val calls = part(checkNotNull(FlutterWebRTCPlugin.sharedSingleton), "methodCallHandler")
        val observers = part(calls, "mPeerConnectionObservers") as Map<*, *>
        observers.values.filterNotNull().count { observer ->
            val connection = part(observer, "peerConnection") as PeerConnection
            val configuration = part(observer, "configuration") as RTCConfiguration
            configuration.networkPreference = kind ?: AdapterType.UNKNOWN
            if (receiving != null) configuration.iceConnectionReceivingTimeout = receiving
            if (unwritable != null) {
                configuration.iceUnwritableTimeMs = unwritable
                configuration.iceUnwritableMinChecks = 2
            }
            connection.setConfiguration(configuration)
        }
    } catch (_: ReflectiveOperationException) {
        0
    }

    private fun part(owner: Any, name: String): Any =
        owner.javaClass.getDeclaredField(name).apply { isAccessible = true }.get(owner)!!

    private companion object {
        val KINDS = mapOf(
            "wifi" to AdapterType.WIFI,
            "mobile" to AdapterType.CELLULAR,
            "ethernet" to AdapterType.ETHERNET,
        )
    }
}
