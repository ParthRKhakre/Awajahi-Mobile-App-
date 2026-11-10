package `in`.awajahi.awajahi

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Mobile sheet #27 / #28 — receive photos and PDFs shared from the gallery,
 * WhatsApp, Files or any other app.
 *
 * A shared item arrives as a content:// URI that is only readable while this
 * intent is alive, so each one is copied into the app's cache straight away.
 * Dart asks for them with `take` (which also clears them, so a share is
 * handled once) and is told about later ones with `sharedAvailable`.
 */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private val pending = mutableListOf<Map<String, String>>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "take" -> {
                        val out = ArrayList(pending)
                        pending.clear()
                        result.success(out)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        collect(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (collect(intent)) channel?.invokeMethod("sharedAvailable", null)
    }

    /** Copies whatever [intent] shares into the cache. True if anything was added. */
    private fun collect(intent: Intent?): Boolean {
        if (intent == null) return false
        val uris: List<Uri> = when (intent.action) {
            Intent.ACTION_SEND -> listOfNotNull(streamExtra(intent))
            Intent.ACTION_SEND_MULTIPLE -> streamListExtra(intent)
            else -> emptyList()
        }
        if (uris.isEmpty()) return false
        // Consume the intent so a rotation or a return to the app does not
        // offer the same files again.
        intent.action = Intent.ACTION_MAIN
        intent.removeExtra(Intent.EXTRA_STREAM)

        val dir = File(cacheDir, "shared").apply { mkdirs() }
        var added = false
        for ((i, uri) in uris.take(MAX_FILES).withIndex()) {
            try {
                val mime = contentResolver.getType(uri) ?: intent.type ?: "application/octet-stream"
                if (!mime.startsWith("image/") && mime != "application/pdf") continue
                val name = displayName(uri) ?: "shared_$i${extensionFor(mime)}"
                val safe = name.replace(Regex("[^A-Za-z0-9._ -]"), "_").take(80)
                val target = File(dir, "${System.currentTimeMillis()}_${i}_$safe")
                contentResolver.openInputStream(uri)?.use { input ->
                    target.outputStream().use { input.copyTo(it) }
                } ?: continue
                pending.add(mapOf("path" to target.absolutePath, "name" to name, "mime" to mime))
                added = true
            } catch (_: Exception) {
                // One unreadable item should not lose the rest of the share.
            }
        }
        return added
    }

    @Suppress("DEPRECATION")
    private fun streamExtra(intent: Intent): Uri? =
        if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else intent.getParcelableExtra(Intent.EXTRA_STREAM)

    @Suppress("DEPRECATION")
    private fun streamListExtra(intent: Intent): List<Uri> =
        (if (Build.VERSION.SDK_INT >= 33) intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)) ?: emptyList()

    private fun displayName(uri: Uri): String? = try {
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0) else null
        }
    } catch (_: Exception) { null }

    private fun extensionFor(mime: String) = when (mime) {
        "application/pdf" -> ".pdf"
        "image/png" -> ".png"
        "image/webp" -> ".webp"
        else -> ".jpg"
    }

    companion object {
        private const val CHANNEL = "in.awajahi/share"
        private const val MAX_FILES = 20
    }
}
