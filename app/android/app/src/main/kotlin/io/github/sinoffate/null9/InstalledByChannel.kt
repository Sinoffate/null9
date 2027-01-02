package io.github.sinoffate.null9

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Tells `lib/updates/installed_by.dart` which app installed this version of Null9. */
class InstalledByChannel(private val context: Context, messenger: BinaryMessenger) {
    init {
        MethodChannel(messenger, "null9/installed-by").setMethodCallHandler { call, result ->
            when (call.method) {
                "installer" -> result.success(installer())
                else -> result.notImplemented()
            }
        }
    }

    /** Its package and its name. Null if Android doesn't know, or the app is gone. */
    private fun installer(): List<String>? {
        val packages = context.packageManager
        val installer = try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                packages.getInstallSourceInfo(context.packageName).installingPackageName
            } else {
                @Suppress("DEPRECATION")
                packages.getInstallerPackageName(context.packageName)
            }
        } catch (_: PackageManager.NameNotFoundException) {
            null
        } ?: return null
        val name = try {
            packages.getApplicationLabel(packages.getApplicationInfo(installer, 0)).toString()
        } catch (_: PackageManager.NameNotFoundException) {
            // Before Android 11, it also names an app that is gone.
            return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) listOf(installer, installer) else null
        }
        return listOf(installer, name)
    }
}
