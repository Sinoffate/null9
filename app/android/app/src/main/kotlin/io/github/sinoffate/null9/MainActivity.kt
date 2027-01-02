package io.github.sinoffate.null9

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.media.projection.MediaProjectionManager
import android.net.Uri
import android.os.Bundle
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.io.InputStream
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    private var updates: UpdateInstaller? = null

    /** Waits for the person to pick a place for a file, or files to send. */
    private var picking: MethodChannel.Result? = null

    /** Waits for the person to answer a question about a permission. */
    private var asking: (() -> Unit)? = null

    /** Waits for the person to answer whether the screen may be captured. */
    private var capturing: ((Intent?) -> Unit)? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        AppEngine.screen = this
        AppEngine.followScreenOn()
        // After a rotation or a return from the recent apps, it was opened already.
        val isOld = intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        if (savedInstanceState == null && !isOld) {
            pass(intent)
            // Only here, because a screen that is open already was not started.
            AppEngine.starts?.onIntent(intent)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        pass(intent)
    }

    private fun pass(intent: Intent) {
        AppEngine.notices?.onIntent(intent)
        AppEngine.links?.onIntent(intent)
        VoiceWidgets.onIntent(this, intent)
    }

    override fun provideFlutterEngine(context: Context): FlutterEngine = AppEngine.get(context)

    /** The background service still needs it after the last screen is gone. */
    override fun shouldDestroyEngineWithHost(): Boolean = !BackgroundService.isHeld

    override fun onDestroy() {
        if (AppEngine.screen === this) {
            AppEngine.youtube?.onScreenGone()
            AppEngine.screen = null
        }
        // The Dart code can live on, and must not wait for a screen that is gone.
        asking?.invoke()
        asking = null
        capturing?.invoke(null)
        capturing = null
        picking?.success(null)
        picking = null
        super.onDestroy()
    }

    /** Asks the person for [permission]. Android answers by itself if they refused before. */
    fun askFor(permission: String, onAnswer: () -> Unit) {
        asking?.invoke()
        asking = onAnswer
        requestPermissions(arrayOf(permission), ASK)
    }

    /**
     * Lets Android ask the person whether, and what, to capture. Answers with what allows
     * that once, or with null.
     */
    fun askToCapture(onAnswer: (Intent?) -> Unit) {
        capturing?.invoke(null)
        capturing = onAnswer
        val question = getSystemService(MediaProjectionManager::class.java)
            .createScreenCaptureIntent()
        try {
            startActivityForResult(question, CAPTURE)
        } catch (_: ActivityNotFoundException) {
            capturing = null
            onAnswer(null)
        }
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
                    "pick" -> pick(result)
                    "open" -> open(call.arguments as String, result)
                    "read" -> read(call.arguments as Int, result)
                    "close" -> close(call.arguments as Int, result)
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
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("application/octet-stream")
            .putExtra(Intent.EXTRA_TITLE, name)
        ask(intent, PICK_PLACE, result)
    }

    private fun pick(result: MethodChannel.Result) {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("*/*")
            .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        ask(intent, PICK_FILES, result)
    }

    private fun ask(intent: Intent, code: Int, result: MethodChannel.Result) {
        if (picking != null) {
            result.error("busy", "Another file window is open", null)
            return
        }
        picking = result
        try {
            startActivityForResult(intent, code)
        } catch (e: ActivityNotFoundException) {
            picking = null
            result.error("none", "This device has no window for files", null)
        }
    }

    @Deprecated("The replacement needs another kind of activity than Flutter's")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == CAPTURE) {
            val onAnswer = capturing
            capturing = null
            onAnswer?.invoke(data.takeIf { resultCode == Activity.RESULT_OK })
            return
        }
        if (requestCode == PICK_FILES) {
            describe(data.takeIf { resultCode == Activity.RESULT_OK })
            return
        }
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
        if (!isFromAnotherApp(Uri.parse(place))) {
            result.error("place", "That place can't be used", null)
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
     * Whether an address from a file window belongs to another app. Any app can offer
     * itself as that window, and must not be able to point into Null9's own files.
     */
    private fun isFromAnotherApp(place: Uri): Boolean {
        if (place.scheme != ContentResolver.SCHEME_CONTENT) return false
        // Android allows a user number in front, as in "0@authority".
        val authority = place.authority?.substringAfterLast('@') ?: return false
        return packageManager.resolveContentProvider(authority, 0)?.packageName != packageName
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

    /** Answers with the place, name and size of each file that the person picked. */
    private fun describe(data: Intent?) {
        val result = picking ?: return
        picking = null
        val clip = data?.clipData
        val places = if (clip != null) {
            (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri }
        } else {
            listOfNotNull(data?.data)
        }.map {
            // Reading parses the text again, so the check must see what that gives.
            Uri.parse(it.toString())
        }
        inBackground(result, "The files could not be read") {
            if (!places.all(::isFromAnotherApp)) throw IOException("Not another app's file")
            val files = places.map { place ->
                var name: String? = null
                var size: Long? = null
                contentResolver.query(place, null, null, null, null)?.use {
                    if (it.moveToFirst()) {
                        val nameAt = it.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        val sizeAt = it.getColumnIndex(OpenableColumns.SIZE)
                        if (nameAt >= 0) name = it.getString(nameAt)
                        if (sizeAt >= 0 && !it.isNull(sizeAt)) size = it.getLong(sizeAt)
                    }
                }
                mapOf(
                    "place" to place.toString(),
                    "name" to (name ?: "file"),
                    "size" to (size ?: count(place)),
                )
            }
            runOnUiThread { toSend.addAll(places.map { it.toString() }) }
            files
        }
    }

    /** The size of a file whose app does not say. */
    private fun count(place: Uri): Long {
        val source = contentResolver.openInputStream(place) ?: throw IOException("Gone")
        return source.use {
            val part = ByteArray(PART_BYTES)
            var size = 0L
            while (true) {
                val got = it.read(part)
                if (got < 0) break
                size += got
            }
            size
        }
    }

    private fun open(place: String, result: MethodChannel.Result) {
        if (place !in toSend) {
            result.error("place", "That file was not picked", null)
            return
        }
        inBackground(result, "The file could not be read") {
            val source = contentResolver.openInputStream(Uri.parse(place))
                ?: throw IOException("Gone")
            synchronized(reading) {
                reading[++lastReading] = source
                lastReading
            }
        }
    }

    /** Answers with the next part of a file, or null at its end. */
    private fun read(id: Int, result: MethodChannel.Result) {
        inBackground(result, "The file could not be read") {
            val source = synchronized(reading) { reading[id] } ?: throw IOException("Closed")
            val part = ByteArray(PART_BYTES)
            val got = source.read(part)
            if (got < 0) null else part.copyOf(got)
        }
    }

    private fun close(id: Int, result: MethodChannel.Result) {
        val source = synchronized(reading) { reading.remove(id) }
        inBackground(result, "The file could not be closed") {
            source?.close()
            null
        }
    }

    /** Answers with what [work] gives, without making the screen wait for it. */
    private fun inBackground(
        result: MethodChannel.Result,
        problem: String,
        work: () -> Any?,
    ) {
        thread {
            val answer = runCatching(work)
            runOnUiThread {
                if (answer.isSuccess) {
                    result.success(answer.getOrNull())
                } else {
                    result.error("read", problem, null)
                }
            }
        }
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
        const val PICK_FILES = 9002
        const val PART_BYTES = 256 * 1024
        const val ASK = 9009
        const val CAPTURE = 9010

        // The app can outlive a screen, and so can a file that it sends or saves.

        /** The places that the person picked. Nothing else may be written or removed. */
        val picked = mutableSetOf<String>()

        /** The files that the person picked to send. Nothing else may be read. */
        val toSend = mutableSetOf<String>()

        /** The files that are being read, by number. */
        val reading = mutableMapOf<Int, InputStream>()
        var lastReading = 0

        /** Those of the picked places that hold nothing the person could lose. */
        val empty = mutableSetOf<String>()
    }
}
