package io.github.sinoffate.null9

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    private var updates: UpdateInstaller? = null

    /** Waits for the person to pick a place for a file. */
    private var picking: MethodChannel.Result? = null

    /** Waits for the person to answer a question about a permission. */
    private var asking: (() -> Unit)? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        AppEngine.screen = this
        // After a rotation or a return from the recent apps, it was opened already.
        val isOld = intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        if (savedInstanceState == null && !isOld) AppEngine.notices?.onIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        AppEngine.notices?.onIntent(intent)
    }

    override fun provideFlutterEngine(context: Context): FlutterEngine = AppEngine.get(context)

    /** The background service still needs it after the last screen is gone. */
    override fun shouldDestroyEngineWithHost(): Boolean = !BackgroundService.isHeld

    override fun onDestroy() {
        if (AppEngine.screen === this) AppEngine.screen = null
        // The Dart code can live on, and must not wait for a screen that is gone.
        asking?.invoke()
        asking = null
        picking?.success(null)
        picking = null
        super.onDestroy()
    }

    /** Asks the person for [permission]. Android answers by itself if they refused before. */
    fun ask(permission: String, onAnswer: () -> Unit) {
        asking?.invoke()
        asking = onAnswer
        requestPermissions(arrayOf(permission), ASK)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != ASK) return
        asking?.invoke()
        asking = null
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        updates = UpdateInstaller(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "null9/files")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "create" -> create(call.arguments as String, result)
                    "fill" -> {
                        val (place, path) = call.arguments as List<*>
                        fill(place as String, File(path as String), result)
                    }
                    "remove" -> remove(call.arguments as String, result)
                    else -> result.notImplemented()
                }
            }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        updates?.close()
        updates = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onResume() {
        super.onResume()
        updates?.onResume()
    }

    override fun onPause() {
        updates?.onPause()
        super.onPause()
    }

    private fun create(name: String, result: MethodChannel.Result) {
        if (picking != null) {
            result.error("busy", "Another file is being saved", null)
            return
        }
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("application/octet-stream")
            .putExtra(Intent.EXTRA_TITLE, name)
        picking = result
        try {
            startActivityForResult(intent, PICK_PLACE)
        } catch (e: ActivityNotFoundException) {
            picking = null
            result.error("none", "This device has no window for saving files", null)
        }
    }

    @Deprecated("The replacement needs another kind of activity than Flutter's")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != PICK_PLACE) {
            @Suppress("DEPRECATION")
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val place = data?.data?.toString().takeIf { resultCode == Activity.RESULT_OK }
        val result = picking ?: return
        picking = null
        if (place == null) {
            result.success(null)
            return
        }
        thread {
            val isNew = holdsNothing(Uri.parse(place))
            runOnUiThread {
                picked.add(place)
                if (isNew) empty.add(place) else empty.remove(place)
                result.success(place)
            }
        }
    }

    /**
     * Whether a place surely holds nothing. The person can also pick a file that they
     * already have, to replace it.
     */
    private fun holdsNothing(place: Uri): Boolean = try {
        contentResolver.query(place, null, null, null, null)?.use {
            val size = it.getColumnIndex(OpenableColumns.SIZE)
            it.moveToFirst() && size >= 0 && !it.isNull(size) && it.getLong(size) == 0L
        } ?: false
    } catch (e: Exception) {
        false
    }

    private fun fill(place: String, from: File, result: MethodChannel.Result) {
        if (place !in picked) {
            result.error("place", "That place was not picked", null)
            return
        }
        thread {
            val problem = try {
                val to = contentResolver.openOutputStream(Uri.parse(place), "wt")
                    ?: throw IOException("Nothing to write to")
                to.use { from.inputStream().use { source -> source.copyTo(it) } }
                null
            } catch (e: Exception) {
                e
            }
            runOnUiThread {
                if (problem == null) {
                    picked.remove(place)
                    empty.remove(place)
                    result.success(null)
                } else {
                    result.error("write", "The file could not be written", null)
                }
            }
        }
    }

    /** Takes away the empty file that picking a place made, and never one with content. */
    private fun remove(place: String, result: MethodChannel.Result) {
        if (picked.remove(place) && empty.remove(place)) {
            try {
                DocumentsContract.deleteDocument(contentResolver, Uri.parse(place))
            } catch (e: Exception) {
                // Not every place allows it.
            }
        }
        result.success(null)
    }

    private companion object {
        const val PICK_PLACE = 9001
        const val ASK = 9009

        /** The places that the person picked. Nothing else may be written or removed. */
        val picked = mutableSetOf<String>()

        /** Those of them that hold nothing the person could lose. */
        val empty = mutableSetOf<String>()
    }
}
