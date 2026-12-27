package io.github.sinoffate.null9

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Tells the Dart code whether Null9 may use the microphone. */
class MicrophoneChannel(private val context: Context, messenger: BinaryMessenger) {
    init {
        MethodChannel(messenger, "null9/microphone").setMethodCallHandler(::onCall)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "look" -> result.success(problem())
            "inUse" -> result.success(inUse())
            "ask" -> {
                val screen = AppEngine.screen
                if (isAllowed() || screen == null) {
                    result.success(problem())
                } else {
                    screen.askFor(PERMISSION) { result.success(problem()) }
                }
            }
            "openSettings" -> result.success(openSettings())
            else -> result.notImplemented()
        }
    }

    private fun isAllowed() =
        context.checkSelfPermission(PERMISSION) == PackageManager.PERMISSION_GRANTED

    /** Only right after the person was asked once. Before that, Android says "blocked". */
    private fun problem(): String? = when {
        !isAllowed() -> {
            val canAsk = AppEngine.screen?.shouldShowRequestPermissionRationale(PERMISSION)
            if (canAsk == true) "refused" else "blocked"
        }
        !hasMicrophone() -> "missing"
        else -> null
    }

    private fun hasMicrophone() =
        context.getSystemService(AudioManager::class.java)
            .getDevices(AudioManager.GET_DEVICES_INPUTS)
            .any { it.type !in NOT_MICROPHONES }

    /** The microphone that Android records from now, or null if that is not clear. */
    private fun inUse(): Map<String, String>? {
        val device = context.getSystemService(AudioManager::class.java)
            .activeRecordingConfigurations
            .mapNotNull { it.audioDevice }
            // Another app can record too, and Android does not say which one is ours.
            .distinctBy { it.id }
            .singleOrNull() ?: return null
        return mapOf("id" to idOf(device), "name" to device.productName.toString())
    }

    /** What flutter_webrtc calls it, in AudioUtils.getAudioDeviceId. */
    private fun idOf(device: AudioDeviceInfo) = when (device.type) {
        AudioDeviceInfo.TYPE_BUILTIN_MIC ->
            "microphone-" + if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) device.address else ""
        AudioDeviceInfo.TYPE_WIRED_HEADSET -> "wired-headset"
        AudioDeviceInfo.TYPE_BLUETOOTH_SCO -> "bluetooth"
        else -> device.id.toString()
    }

    private fun openSettings(): Boolean {
        val screen = AppEngine.screen ?: return false
        return try {
            screen.startActivity(
                Intent(
                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.fromParts("package", context.packageName, null),
                ),
            )
            true
        } catch (_: ActivityNotFoundException) {
            false
        }
    }

    private companion object {
        const val PERMISSION = Manifest.permission.RECORD_AUDIO

        val NOT_MICROPHONES = setOf(
            AudioDeviceInfo.TYPE_TELEPHONY,
            AudioDeviceInfo.TYPE_FM_TUNER,
            AudioDeviceInfo.TYPE_TV_TUNER,
        )
    }
}
