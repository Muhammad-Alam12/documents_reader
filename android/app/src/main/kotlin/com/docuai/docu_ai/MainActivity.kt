package com.docuai.docu_ai

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * Receives files from other apps ("Open with DocuAI" = ACTION_VIEW, "Share
 * to DocuAI" = ACTION_SEND / SEND_MULTIPLE). Each content:// or file:// URI
 * is copied into the app's cache ("incoming/") with its display name, then
 * handed to Dart on the "docuai/incoming" channel, which imports it into
 * the library and opens it.
 *
 *   Dart -> "takePending": {files: received so far (then cleared),
 *            receiving: true while a copy is still running}
 *   Kotlin -> "filesReceived": new files are waiting (Dart then takes them)
 */
class MainActivity : FlutterActivity() {
    private val io = Executors.newSingleThreadExecutor()
    private var channel: MethodChannel? = null
    private val pending = mutableListOf<Map<String, Any?>>()
    private var lastHandled: Intent? = null
    @Volatile private var receiving = 0

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "takePending" -> synchronized(pending) {
                        result.success(mapOf("files" to ArrayList(pending), "receiving" to (receiving > 0)))
                        pending.clear()
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Not again after a rotation / process restore: the file was taken.
        if (savedInstanceState == null) handle(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handle(intent)
    }

    private fun urisOf(intent: Intent): List<Uri> {
        val out = mutableListOf<Uri>()
        when (intent.action) {
            Intent.ACTION_VIEW, Intent.ACTION_EDIT -> intent.data?.let { out.add(it) }
            Intent.ACTION_SEND -> {
                streamExtra(intent)?.let { out.add(it) }
                if (out.isEmpty()) intent.clipData?.let { c ->
                    if (c.itemCount > 0) c.getItemAt(0).uri?.let { out.add(it) }
                }
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                streamListExtra(intent)?.let { out.addAll(it) }
                if (out.isEmpty()) intent.clipData?.let { c ->
                    for (i in 0 until c.itemCount) c.getItemAt(i).uri?.let { out.add(it) }
                }
            }
        }
        return out
    }

    @Suppress("DEPRECATION")
    private fun streamExtra(intent: Intent): Uri? =
        if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else intent.getParcelableExtra(Intent.EXTRA_STREAM)

    @Suppress("DEPRECATION")
    private fun streamListExtra(intent: Intent): List<Uri>? =
        if (Build.VERSION.SDK_INT >= 33) intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)

    private fun handle(intent: Intent?) {
        if (intent == null || intent === lastHandled) return
        // Launched again from Recents: the original intent is replayed.
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        val uris = urisOf(intent)
        if (uris.isEmpty()) return
        lastHandled = intent
        val mime = intent.type
        // Read while the URI grant is certainly alive, off the UI thread.
        receiving++
        io.execute {
            val files = uris.mapNotNull { copy(it, if (uris.size == 1) mime else null) }
            synchronized(pending) {
                pending.addAll(files)
                receiving--
            }
            // Dart takes them with "takePending" (now, or as soon as it is
            // ready: it also asks once on start-up).
            runOnUiThread { channel?.invokeMethod("filesReceived", null) }
        }
    }

    private fun copy(uri: Uri, typeHint: String?): Map<String, Any?>? = try {
        val cr = contentResolver
        var name: String? = null
        var size: Long? = null
        if (uri.scheme == "content") {
            cr.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)
                ?.use { c ->
                    if (c.moveToFirst()) {
                        val n = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        val s = c.getColumnIndex(OpenableColumns.SIZE)
                        if (n >= 0 && !c.isNull(n)) name = c.getString(n)
                        if (s >= 0 && !c.isNull(s)) size = c.getLong(s)
                    }
                }
        }
        if (name.isNullOrBlank()) name = uri.lastPathSegment?.substringAfterLast('/')
        if (name.isNullOrBlank()) name = "Document"
        val mime = (if (uri.scheme == "content") cr.getType(uri) else null) ?: typeHint
        val dir = File(cacheDir, "incoming/${System.nanoTime()}").apply { mkdirs() }
        val safe = name!!.replace(Regex("[\\\\/:*?\"<>|\\x00-\\x1F]"), "_").trim().ifEmpty { "Document" }
        val dest = File(dir, safe)
        val input = if (uri.scheme == "file") java.io.FileInputStream(File(uri.path!!))
                    else cr.openInputStream(uri)
        input!!.use { i -> dest.outputStream().use { o -> i.copyTo(o) } }
        Log.i(TAG, "received $safe (${dest.length()} bytes, $mime) from ${uri.scheme}")
        mapOf("path" to dest.absolutePath, "name" to safe, "mime" to mime, "size" to (size ?: dest.length()))
    } catch (e: Throwable) {
        Log.e(TAG, "could not read $uri: $e")
        mapOf("error" to (e.message ?: e.toString()), "name" to (uri.lastPathSegment ?: "file"))
    }

    companion object {
        private const val CHANNEL = "docuai/incoming"
        private const val TAG = "DocuAI"
    }
}
