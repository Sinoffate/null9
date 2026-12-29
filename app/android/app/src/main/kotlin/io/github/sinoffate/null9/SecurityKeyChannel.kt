package io.github.sinoffate.null9

import android.content.Context
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbManager
import android.os.Handler
import android.os.Looper
import com.yubico.yubikit.android.YubiKitManager
import com.yubico.yubikit.android.transport.nfc.NfcConfiguration
import com.yubico.yubikit.android.transport.nfc.NfcNotAvailable
import com.yubico.yubikit.android.transport.nfc.NfcYubiKeyDevice
import com.yubico.yubikit.android.transport.usb.DeviceFilter
import com.yubico.yubikit.android.transport.usb.UsbConfiguration
import com.yubico.yubikit.core.YubiKeyDevice
import com.yubico.yubikit.core.application.CommandState
import com.yubico.yubikit.core.fido.CtapException
import com.yubico.yubikit.fido.client.AuthInvalidClientError
import com.yubico.yubikit.fido.client.ClientError
import com.yubico.yubikit.fido.client.PinRequiredClientError
import com.yubico.yubikit.fido.client.WebAuthnClient
import com.yubico.yubikit.fido.client.clientdata.ClientDataProvider
import com.yubico.yubikit.fido.webauthn.AttestationConveyancePreference
import com.yubico.yubikit.fido.webauthn.AuthenticatorAssertionResponse
import com.yubico.yubikit.fido.webauthn.AuthenticatorAttestationResponse
import com.yubico.yubikit.fido.webauthn.AuthenticatorSelectionCriteria
import com.yubico.yubikit.fido.webauthn.PublicKeyCredential
import com.yubico.yubikit.fido.webauthn.PublicKeyCredentialCreationOptions
import com.yubico.yubikit.fido.webauthn.PublicKeyCredentialDescriptor
import com.yubico.yubikit.fido.webauthn.PublicKeyCredentialParameters
import com.yubico.yubikit.fido.webauthn.PublicKeyCredentialRequestOptions
import com.yubico.yubikit.fido.webauthn.PublicKeyCredentialRpEntity
import com.yubico.yubikit.fido.webauthn.PublicKeyCredentialUserEntity
import com.yubico.yubikit.fido.webauthn.ResidentKeyRequirement
import com.yubico.yubikit.fido.webauthn.UserVerificationRequirement
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import kotlin.concurrent.thread

/**
 * Asks a security key, plugged in or held against the phone, to sign something. The Dart
 * code decides for which server, in `key_order.dart`.
 */
class SecurityKeyChannel(private val context: Context, messenger: BinaryMessenger) {
    private val main = Handler(Looper.getMainLooper())
    private var asking: Asking? = null

    init {
        MethodChannel(messenger, "null9/security_keys").setMethodCallHandler(::onCall)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "add", "sign" -> {
                val screen = AppEngine.screen
                if (asking != null || screen == null) {
                    result.error("failed", null, null)
                } else {
                    asking = Asking(call, screen, result).also { it.start() }
                }
            }
            "cancel" -> {
                asking?.cancel()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /** One question to a key. Everything but [answer] runs on the main thread. */
    private inner class Asking(
        private val call: MethodCall,
        private val screen: MainActivity,
        private val result: MethodChannel.Result,
    ) {
        private val isNew = call.method == "add"
        private val kit = YubiKitManager(context)
        private val state = CommandState()
        private var isWorking = false
        private var isDone = false
        private val giveUp = Runnable { stop("tooLate") }

        fun start() {
            main.postDelayed(giveUp, PATIENCE)
            kit.startUsbDiscovery(UsbConfiguration().setDeviceFilter(KeysOfAnyMaker(context))) {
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
            if (asking === this) asking = null
            main.removeCallbacks(giveUp)
            state.cancel()
            kit.stopUsbDiscovery()
            // The screen can be gone by now.
            runCatching { kit.stopNfcDiscovery(screen) }
        }

        private fun answer(key: YubiKeyDevice): Map<String, ByteArray?> {
            val pin = call.argument<String>("pin")?.toCharArray()
            try {
                WebAuthnClient.create(key, emptyList()).use {
                    return if (isNew) add(it, pin) else sign(it, pin)
                }
            } finally {
                pin?.fill('0')
            }
        }

        private fun add(client: WebAuthnClient, pin: CharArray?): Map<String, ByteArray?> {
            val made = client.makeCredential(
                clientData(),
                PublicKeyCredentialCreationOptions(
                    PublicKeyCredentialRpEntity("Null9", rpId),
                    PublicKeyCredentialUserEntity(
                        call.argument<String>("userName")!!,
                        call.argument<ByteArray>("userId")!!,
                        call.argument<String>("displayName")!!,
                    ),
                    // The kit takes it from the client data.
                    ByteArray(0),
                    call.argument<List<Int>>("algorithms")!!.map {
                        PublicKeyCredentialParameters(KIND, it)
                    },
                    PATIENCE,
                    credentials(),
                    AuthenticatorSelectionCriteria(
                        null,
                        ResidentKeyRequirement.DISCOURAGED,
                        UserVerificationRequirement.PREFERRED,
                    ),
                    AttestationConveyancePreference.NONE,
                    null,
                ),
                rpId,
                pin,
                null,
                state,
            )
            val response = made.response as AuthenticatorAttestationResponse
            return mapOf("id" to made.rawId, "attestation" to response.attestationObject)
        }

        private fun sign(client: WebAuthnClient, pin: CharArray?): Map<String, ByteArray?> {
            val signed: PublicKeyCredential = client.getAssertion(
                clientData(),
                PublicKeyCredentialRequestOptions(
                    ByteArray(0),
                    PATIENCE,
                    rpId,
                    credentials(),
                    UserVerificationRequirement.PREFERRED,
                    null,
                ),
                rpId,
                pin,
                state,
            )
            val response = signed.response as AuthenticatorAssertionResponse
            return mapOf(
                "id" to signed.rawId,
                "data" to response.authenticatorData,
                "signature" to response.signature,
                "user" to response.userHandle,
            )
        }

        private val rpId = call.argument<String>("rpId")!!

        private fun clientData() =
            ClientDataProvider.fromClientDataJson(call.argument<ByteArray>("clientData")!!)

        private fun credentials() = call.argument<List<ByteArray>>("credentials")!!.map {
            PublicKeyCredentialDescriptor(KIND, it)
        }

        /** The name of a `KeyProblem` in the Dart code, and how many tries a PIN has left. */
        private fun explain(problem: Throwable): Pair<String, Int?> = when (problem) {
            is PinRequiredClientError -> "pinNeeded" to null
            is AuthInvalidClientError -> when {
                // Without the finger, the PIN still works.
                problem.authType != AuthInvalidClientError.AuthType.PIN -> "pinNeeded" to null
                problem.retries == 0 -> "pinBlocked" to null
                else -> "pinWrong" to problem.retries.takeIf { it > 0 }
            }
            is ClientError -> (problem.cause as? CtapException)?.let { explain(it) to null }
                ?: when (problem.errorCode) {
                    ClientError.Code.TIMEOUT -> "tooLate"
                    ClientError.Code.CONFIGURATION_UNSUPPORTED -> "unfit"
                    ClientError.Code.DEVICE_INELIGIBLE ->
                        if (isNew) "alreadyAdded" else "unknownKey"
                    else -> "failed"
                }.let { it to null }
            is CtapException -> explain(problem) to null
            else -> "failed" to null
        }

        private fun explain(problem: CtapException) = when (problem.ctapError) {
            CtapException.ERR_CREDENTIAL_EXCLUDED -> "alreadyAdded"
            CtapException.ERR_NO_CREDENTIALS -> "unknownKey"
            CtapException.ERR_PIN_INVALID, CtapException.ERR_PIN_AUTH_INVALID -> "pinWrong"
            CtapException.ERR_PIN_BLOCKED, CtapException.ERR_PIN_AUTH_BLOCKED -> "pinBlocked"
            CtapException.ERR_PUAT_REQUIRED,
            CtapException.ERR_UV_BLOCKED,
            CtapException.ERR_UV_INVALID,
            -> "pinNeeded"
            CtapException.ERR_TIMEOUT,
            CtapException.ERR_ACTION_TIMEOUT,
            CtapException.ERR_USER_ACTION_TIMEOUT,
            -> "tooLate"
            CtapException.ERR_OPERATION_DENIED, CtapException.ERR_KEEPALIVE_CANCEL -> "cancelled"
            CtapException.ERR_UNSUPPORTED_ALGORITHM,
            CtapException.ERR_UNSUPPORTED_OPTION,
            CtapException.ERR_KEY_STORE_FULL,
            -> "unfit"
            else -> "failed"
        }
    }

    /**
     * Lets the kit also use keys that Yubico did not make. Android asks the person about
     * each device, so this must leave out mice, headsets and the like.
     */
    private class KeysOfAnyMaker(context: Context) : DeviceFilter() {
        private val usb = context.getSystemService(Context.USB_SERVICE) as UsbManager?

        override fun checkVendorProductIds(vendorId: Int, productId: Int) =
            usb?.deviceList.orEmpty().values.any {
                it.vendorId == vendorId && it.productId == productId && looksLikeKey(it)
            }

        /** FIDO keys speak in parts of 64 bytes, both ways, and are no mouse or keyboard. */
        private fun looksLikeKey(device: UsbDevice) =
            (0 until device.interfaceCount).map(device::getInterface).any { part ->
                val ends = (0 until part.endpointCount).map(part::getEndpoint).filter {
                    it.type == UsbConstants.USB_ENDPOINT_XFER_INT &&
                        it.maxPacketSize == FIDO_PART_BYTES
                }
                part.interfaceClass == UsbConstants.USB_CLASS_HID &&
                    part.interfaceSubclass == 0 &&
                    ends.any { it.direction == UsbConstants.USB_DIR_IN } &&
                    ends.any { it.direction == UsbConstants.USB_DIR_OUT }
            }
    }

    private companion object {
        const val PATIENCE = 60_000L
        const val NFC_TIMEOUT = 10_000
        const val FIDO_PART_BYTES = 64
        const val KIND = "public-key"
    }
}
