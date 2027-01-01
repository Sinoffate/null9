package io.github.sinoffate.null9

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Only for the trial of issue 971: sends the app's connections over the Wi-Fi. */
class TrialChannel(context: Context, messenger: BinaryMessenger) {
    private val system = context.getSystemService(ConnectivityManager::class.java)
    private var wifi: Network? = null
    private var asked: ConnectivityManager.NetworkCallback? = null
    private val main = Handler(Looper.getMainLooper())

    init {
        MethodChannel(messenger, "null9/trial").setMethodCallHandler { call, result ->
            when (call.method) {
                "ask" -> ask(result)
                "bind" -> result.success("${system.bindProcessToNetwork(wifi)} $wifi")
                "unbind" -> result.success("${system.bindProcessToNetwork(null)}")
                "state" -> result.success(state())
                else -> result.notImplemented()
            }
        }
    }

    /** Asks for the Wi-Fi, with or without internet, and keeps it as long as the app lives. */
    private fun ask(result: MethodChannel.Result) {
        var isAnswered = false
        fun answer(text: String) = main.post {
            if (!isAnswered) result.success(text)
            isAnswered = true
        }
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .build()
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                wifi = network
                answer("$network")
            }

            override fun onUnavailable() {
                answer("none")
            }
        }
        asked = callback
        system.requestNetwork(request, callback, 10_000)
    }

    @Suppress("DEPRECATION")
    private fun state(): String = system.allNetworks.joinToString("; ") { network ->
        val can = system.getNetworkCapabilities(network)
        val kind = if (can?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true) "wifi" else "mobile"
        val checked = can?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
        "$kind $network checked=$checked default=${network == system.activeNetwork}"
    }
}
