package io.github.sinoffate.null9

import android.content.Context
import android.os.Handler
import android.os.Looper
import com.yubico.yubikit.android.YubiKitManager
import com.yubico.yubikit.android.transport.nfc.NfcConfiguration
import com.yubico.yubikit.android.transport.nfc.NfcNotAvailable
import com.yubico.yubikit.android.transport.nfc.NfcYubiKeyDevice
import com.yubico.yubikit.android.transport.usb.DeviceFilter
import com.yubico.yubikit.android.transport.usb.UsbConfiguration
import com.yubico.yubikit.core.YubiKeyDevice
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import kotlin.concurrent.thread

/**
 * One question to a key that is plugged in or held against the phone. Everything but [answer]
 * runs on the main thread.
 */
abstract class KeyQuestion(
    context: Context,
    private val screen: MainActivity,
    private val filter: DeviceFilter,
    private val result: MethodChannel.Result,
) {
    protected val main = Handler(Looper.getMainLooper())
    private val kit = YubiKitManager(context)
    private var isWorking = false
    private var isDone = false
    private val giveUp = Runnable { stop("tooLate") }

    /** Asks the key, and returns what the Dart code gets. */
    protected abstract fun answer(key: YubiKeyDevice): Map<String, ByteArray?>

    /** The name of the problem in the Dart code, and how many tries a PIN has left. */
    protected abstract fun explain(problem: Throwable): Pair<String, Int?>

    protected abstract fun onEnd()

    fun start() {
        main.postDelayed(giveUp, PATIENCE)
        kit.startUsbDiscovery(UsbConfiguration().setDeviceFilter(filter)) {
            main.post { found(it) }
        }
        try {
            kit.startNfcDiscovery(NfcConfiguration().timeout(NFC_TIMEOUT), screen) {
                main.post { found(it) }
            }
        } catch (_: NfcNotAvailable) {
            // The phone has none, or it is off. A key can still be plugged in.
        }
    }

    fun cancel() = stop("cancelled")

    private fun found(key: YubiKeyDevice) {
        if (isWorking || isDone) return
        isWorking = true
        thread {
            val answer = runCatching { answer(key) }
            main.post {
                isWorking = false
                if (isDone) return@post
                val problem = answer.exceptionOrNull()
                when {
                    problem == null -> {
                        end()
                        result.success(answer.getOrNull())
                    }
                    // It was not held still. The person can hold it there again.
                    key is NfcYubiKeyDevice && problem is IOException -> {}
                    else -> {
                        val (code, triesLeft) = explain(problem)
                        stop(code, triesLeft)
                    }
                }
            }
        }
    }

    private fun stop(code: String, triesLeft: Int? = null) {
        if (isDone) return
        end()
        // What went wrong stays here, because it can hold words of the key.
        result.error(code, null, triesLeft)
    }

    private fun end() {
        isDone = true
        onEnd()
        main.removeCallbacks(giveUp)
        kit.stopUsbDiscovery()
        // The screen can be gone by now.
        runCatching { kit.stopNfcDiscovery(screen) }
    }

    companion object {
        const val PATIENCE = 60_000L
        private const val NFC_TIMEOUT = 10_000
    }
}
