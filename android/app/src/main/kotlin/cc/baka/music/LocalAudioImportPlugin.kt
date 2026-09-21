package cc.baka.music

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.system.Os
import android.webkit.MimeTypeMap
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.Executors
import java.util.concurrent.Future

/** SAF transport only. Rust owns audio probing, identity and indexing.
 * Copies are app-owned; no persisted external grant or content URI path conversion.
 */
class LocalAudioImportPlugin : FlutterPlugin, ActivityAware,
    MethodChannel.MethodCallHandler, PluginRegistry.ActivityResultListener {
    private lateinit var context: Context
    private var channel: MethodChannel? = null
    private var binding: ActivityPluginBinding? = null
    private var pending: MethodChannel.Result? = null
    private var work: Future<*>? = null
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val lock = Any()
    private var generation = 0L
    companion object { private const val REQUEST = 4190 }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "cc.baka.music/local_music").also {
            it.setMethodCallHandler(this)
        }
    }
    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        detach(cancel = true)
        worker.shutdownNow()
    }
    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        this.binding = binding
        binding.addActivityResultListener(this)
    }
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)
    override fun onDetachedFromActivityForConfigChanges() = detach(cancel = false)
    override fun onDetachedFromActivity() = detach(cancel = true)
    private fun detach(cancel: Boolean) {
        binding?.removeActivityResultListener(this)
        binding = null
        if (cancel) {
            synchronized(lock) { generation++ }
            work?.cancel(true)
            pending?.error("local_import_detached", "Import interrupted", null)
            pending = null
        }
    }
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "pickAudioCopy") { result.notImplemented(); return }
        if (pending != null) { result.error("local_import_busy", "Import already active", null); return }
        val activity = binding?.activity
        if (activity == null) { result.error("local_import_detached", "No activity", null); return }
        pending = result
        try {
            activity.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "audio/*"
                putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }, REQUEST)
        } catch (_: Exception) {
            pending = null
            result.error("local_import_picker", "Audio picker unavailable", null)
        }
    }
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST) return false
        val result = pending ?: return true
        if (work?.isDone == false) return true
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            pending = null
            result.success(null)
            return true
        }
        val epoch = synchronized(lock) { generation }
        work = worker.submit {
            try {
                val output = copy(uri, epoch)
                main.post {
                    if (pending === result) { pending = null; result.success(output) }
                }
            } catch (_: Exception) {
                main.post {
                    if (pending === result) {
                        pending = null
                        result.error("local_import_copy", "Audio import failed; original unchanged", null)
                    }
                }
            }
        }
        return true
    }
    private fun copy(uri: Uri, epoch: Long): Map<String, Any> {
        require(uri.scheme == "content")
        val mime = context.contentResolver.getType(uri).orEmpty()
        require(mime.startsWith("audio/"))
        val extension = when (mime.lowercase()) {
            "audio/mpeg", "audio/mp3" -> "mp3"
            "audio/mp4", "audio/x-m4a" -> "m4a"
            "audio/ogg", "audio/x-ogg" -> "ogg"
            "audio/x-aiff" -> "aiff"
            "audio/x-flac" -> "flac"
            "audio/x-wav", "audio/wave" -> "wav"
            else -> MimeTypeMap.getSingleton().getExtensionFromMimeType(mime.lowercase())
        }
        require(extension in setOf("mp3", "flac", "m4a", "aac", "ogg", "opus", "wav", "aiff", "aif", "alac", "ape", "wv", "wma", "dsf", "dff"))
        val root = File(context.filesDir, "local_music_imports")
        check(root.isDirectory || root.mkdirs())
        val key = MessageDigest.getInstance("SHA-256").digest(uri.toString().toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it.toInt() and 0xff) }
        val target = File(root, "$key.$extension")
        val temporary = File.createTempFile(".import-", ".part", root)
        try {
            context.contentResolver.openInputStream(uri).use { input ->
                requireNotNull(input)
                temporary.outputStream().use { output ->
                    val buffer = ByteArray(64 * 1024)
                    var size = 0L
                    while (true) {
                        check(!Thread.currentThread().isInterrupted)
                        val count = input.read(buffer)
                        if (count < 0) break
                        check(count > 0)
                        size += count
                        require(size <= 512L * 1024 * 1024)
                        output.write(buffer, 0, count)
                    }
                    require(size > 0)
                    output.fd.sync()
                }
            }
            synchronized(lock) {
                check(epoch == generation && !Thread.currentThread().isInterrupted)
                // Same provider URI replaces its managed copy atomically, preserving
                // the Rust locator identity. No mutation of the provider original.
                Os.rename(temporary.absolutePath, target.absolutePath)
            }
            return mapOf("directory" to root.canonicalPath, "grantRef" to "android-managed-audio-v1")
        } finally {
            temporary.delete()
        }
    }
}
