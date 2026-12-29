package io.github.sinoffate.null9

import android.content.Context
import com.yubico.yubikit.android.transport.usb.DeviceFilter
import com.yubico.yubikit.core.YubiKeyDevice
import com.yubico.yubikit.core.application.ApplicationNotAvailableException
import com.yubico.yubikit.core.application.BadResponseException
import com.yubico.yubikit.core.application.InvalidPinException
import com.yubico.yubikit.core.smartcard.ApduException
import com.yubico.yubikit.core.smartcard.SW
import com.yubico.yubikit.core.smartcard.SmartCardConnection
import com.yubico.yubikit.core.util.Result
import com.yubico.yubikit.piv.KeyType
import com.yubico.yubikit.piv.PivSession
import com.yubico.yubikit.piv.Slot
import com.yubico.yubikit.piv.jca.PivProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import java.security.MessageDigest
import java.security.PrivateKey
import java.security.Signature
import java.security.cert.X509Certificate
import java.security.spec.MGF1ParameterSpec
import java.security.spec.PSSParameterSpec
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

/**
 * Lets the smart card part of a YubiKey sign something. The Dart code decides which of its
 * certificates to use and what it signs, in `card_order.dart`.
 */
class SmartCardChannel(private val context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "null9/smart_cards")
    private var asking: Asking? = null

    init {
        channel.setMethodCallHandler(::onCall)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "sign" -> {
                val screen = AppEngine.screen
                if (asking != null || screen == null) {
                    result.error("failed", null, null)
                } else {
                    val pin = call.argument<String>("pin")!!
                    asking = Asking(pin, screen, result).also { it.start() }
                    // It takes a while, so it starts before the key is there.
                    thread { rsa }
                }
            }
            "cancel" -> {
                asking?.cancel()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private inner class Asking(
        private val pin: String,
        screen: MainActivity,
        result: MethodChannel.Result,
    ) : KeyQuestion(context, screen, DeviceFilter(), result) {
        override fun onEnd() {
            asking = null
        }

        override fun answer(key: YubiKeyDevice): Map<String, ByteArray?> =
            key.openConnection(SmartCardConnection::class.java).use { connection ->
                val card = PivSession(connection)
                val found = SLOTS.mapNotNull { slot -> read(card, slot)?.let { slot to it } }
                val order = choose(found.map { (_, certificate) -> certificate.encoded })
                    ?: throw NotChosen()
                val (slot, certificate) = found[order["index"] as Int]
                val message = order["message"] as ByteArray
                val signature = when (order["kind"]) {
                    "p256" -> signEc(card, slot, KeyType.ECCP256, "SHA-256", message)
                    "p384" -> signEc(card, slot, KeyType.ECCP384, "SHA-384", message)
                    else -> signRsa(card, slot, message)
                }
                mapOf("certificate" to certificate.encoded, "signature" to signature)
            }

        private fun read(card: PivSession, slot: Slot): X509Certificate? = try {
            card.getCertificate(slot)
        } catch (_: BadResponseException) {
            null
        } catch (problem: ApduException) {
            if (problem.sw != SW.FILE_NOT_FOUND) throw problem
            null
        }

        /** Asks the Dart code, while the key stays where it is. Null if it wants none. */
        private fun choose(certificates: List<ByteArray>): Map<*, *>? {
            val answers = ArrayBlockingQueue<Map<*, *>>(1)
            main.post {
                channel.invokeMethod(
                    "choose",
                    certificates,
                    object : MethodChannel.Result {
                        override fun success(result: Any?) {
                            answers.add(result as? Map<*, *> ?: emptyMap<Any, Any>())
                        }

                        override fun error(code: String, message: String?, details: Any?) =
                            success(null)

                        override fun notImplemented() = success(null)
                    },
                )
            }
            return answers.poll(CHOICE_SECONDS, TimeUnit.SECONDS)?.takeIf { it.isNotEmpty() }
        }

        private fun signEc(
            card: PivSession,
            slot: Slot,
            type: KeyType,
            hash: String,
            message: ByteArray,
        ): ByteArray {
            val digest = MessageDigest.getInstance(hash).digest(message)
            enterPin(card)
            return card.rawSignOrDecrypt(slot, type, digest)
        }

        /** The kit pads what an RSA key signs. */
        private fun signRsa(card: PivSession, slot: Slot, message: ByteArray): ByteArray {
            val provider = rsa
            session.set(card)
            try {
                val keys = KeyStore.getInstance("YKPiv", provider).apply { load(null) }
                val key = keys.getKey(slot.stringAlias, null) as PrivateKey
                val signer = Signature.getInstance("SHA256withRSA/PSS", provider)
                signer.initSign(key)
                signer.setParameter(
                    PSSParameterSpec("SHA-256", "MGF1", MGF1ParameterSpec.SHA256, SALT_BYTES, 1),
                )
                signer.update(message)
                enterPin(card)
                return signer.sign()
            } finally {
                session.remove()
            }
        }

        /** Some keys want it right before they sign, each time. */
        private fun enterPin(card: PivSession) {
            val digits = pin.toCharArray()
            try {
                card.verifyPin(digits)
            } finally {
                digits.fill('0')
            }
        }

        override fun explain(problem: Throwable): Pair<String, Int?> = when (problem) {
            // The Dart code knows why.
            is NotChosen -> "failed" to null
            is InvalidPinException -> when (problem.attemptsRemaining) {
                0 -> "pinBlocked" to null
                else -> "pinWrong" to problem.attemptsRemaining
            }
            is ApplicationNotAvailableException -> "unfit" to null
            is ApduException -> when (problem.sw) {
                // The PIN was right, so nobody touched the key in time.
                SW.SECURITY_CONDITION_NOT_SATISFIED -> "tooLate" to null
                else -> "failed" to null
            }
            else -> problem.cause?.let(::explain) ?: ("failed" to null)
        }
    }

    private class NotChosen : Exception()

    private companion object {
        const val CHOICE_SECONDS = 10L
        const val SALT_BYTES = 32

        /** Where people keep certificates. The others are for old keys. */
        val SLOTS = listOf(
            Slot.AUTHENTICATION,
            Slot.SIGNATURE,
            Slot.KEY_MANAGEMENT,
            Slot.CARD_AUTH,
        )

        /** The card that this thread talks to. */
        val session = ThreadLocal<PivSession>()

        /** The kit makes RSA keys for it, which are not secret, so one has to do. */
        val rsa by lazy {
            PivProvider { callback -> callback.invoke(Result.of { session.get()!! }) }
        }
    }
}
