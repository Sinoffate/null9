package io.github.sinoffate.null9

import android.content.Context
import android.net.ConnectivityManager
import android.net.LocalSocket
import android.net.LocalSocketAddress
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread

/**
 * Makes the connections to a server in the home network, for `lib/home_network/home_link.dart`.
 *
 * Each one is tied to the Wi-Fi, or to a cable, before it goes anywhere. The rest of the app
 * keeps the network that Android chose, so other servers stay in reach over mobile data.
 */
class HomeLinkChannel(context: Context, messenger: BinaryMessenger) {
    private val system = context.getSystemService(ConnectivityManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private var held: Held? = null

    init {
        MethodChannel(messenger, "null9/home_link").setMethodCallHandler(::onCall)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "hold" -> {
                hold()
                result.success(null)
            }
            "release" -> {
                close()
                result.success(null)
            }
            "connect" -> connect(call, result)
            else -> result.notImplemented()
        }
    }

    private fun hold() {
        if (held != null) return
        // It doesn't ask for internet, because there is none.
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .addTransportType(NetworkCapabilities.TRANSPORT_ETHERNET)
            .build()
        val asked = Held()
        try {
            system.requestNetwork(request, asked)
            held = asked
        } catch (_: RuntimeException) {
            // Android has limits for how much apps ask. Then nobody is found at home.
        }
    }

    /** Lets go of the Wi-Fi. Connections that are open stay. */
    fun close() {
        val asked = held ?: return
        held = null
        asked.end()
        system.unregisterNetworkCallback(asked)
    }

    private fun connect(call: MethodCall, result: MethodChannel.Result) {
        val asked = held
        if (asked == null) {
            result.error("network", "Nobody asked for the Wi-Fi", null)
            return
        }
        val to = InetSocketAddress(
            InetAddress.getByAddress(call.argument<ByteArray>("address")!!),
            call.argument<Int>("port")!!,
        )
        val patience = call.argument<Int>("patience")!!.toLong()
        val door = call.argument<String>("door")!!
        thread {
            val problem = try {
                make(asked, to, SystemClock.elapsedRealtime() + patience, door)
                null
            } catch (e: IOException) {
                e.message ?: "No connection"
            }
            main.post {
                if (problem == null) {
                    result.success(null)
                } else {
                    result.error("network", problem, null)
                }
            }
        }
    }

    private fun make(asked: Held, to: InetSocketAddress, end: Long, door: String) {
        val network = asked.await(minOf(end, SystemClock.elapsedRealtime() + LONGEST_WAIT))
            ?: throw IOException("No Wi-Fi")
        val made = network.socketFactory.createSocket()
        val dart = LocalSocket()
        try {
            made.tcpNoDelay = true
            val left = end - SystemClock.elapsedRealtime()
            made.connect(to, left.coerceAtLeast(1).toInt())
            dart.connect(LocalSocketAddress(door, LocalSocketAddress.Namespace.FILESYSTEM))
            Relay(made, dart).start()
        } catch (e: IOException) {
            made.close()
            dart.close()
            throw e
        }
    }

    /** Passes on what Dart and the server say to each other, which only they can read. */
    private inner class Relay(private val made: Socket, private val dart: LocalSocket) {
        private val isHalfOver = AtomicBoolean()

        fun start() {
            val (fromServer, toServer) = made.getInputStream() to made.getOutputStream()
            val (fromDart, toDart) = dart.inputStream to dart.outputStream
            thread { pass(fromDart, toServer) { made.shutdownOutput() } }
            thread { pass(fromServer, toDart) { dart.shutdownOutput() } }
        }

        private fun pass(from: InputStream, to: OutputStream, sayEnd: () -> Unit) {
            try {
                from.copyTo(to)
                sayEnd()
            } catch (_: IOException) {
                // One of them is gone, so the other way ends too.
            }
            if (isHalfOver.getAndSet(true)) {
                close()
            } else {
                // The other way may still have something to say, but not for long.
                main.postDelayed(::close, LONGEST_END)
            }
        }

        private fun close() {
            // Closing alone doesn't wake a thread that still reads from Dart.
            for (end in listOf(made::close, dart::shutdownInput, dart::shutdownOutput, dart::close)) {
                try {
                    end()
                } catch (_: IOException) {
                    // It has ended already.
                }
            }
        }
    }

    /** Keeps the Wi-Fi connected as long as it is registered, and knows which one it is. */
    private class Held : ConnectivityManager.NetworkCallback() {
        private val lock = Object()
        private var network: Network? = null
        private var isOver = false

        override fun onAvailable(network: Network) = synchronized(lock) {
            this.network = network
            lock.notifyAll()
        }

        override fun onLost(network: Network) = synchronized(lock) {
            if (this.network == network) this.network = null
        }

        fun end() = synchronized(lock) {
            isOver = true
            lock.notifyAll()
        }

        /** Waits for the Wi-Fi. Android names one that is connected right after [hold]. */
        fun await(end: Long): Network? = synchronized(lock) {
            while (network == null && !isOver) {
                val left = end - SystemClock.elapsedRealtime()
                if (left <= 0) break
                lock.wait(left)
            }
            network.takeUnless { isOver }
        }
    }

    private companion object {
        const val LONGEST_WAIT = 1_000L
        const val LONGEST_END = 5_000L
    }
}
