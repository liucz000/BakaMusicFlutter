package cc.baka.music

import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.util.UUID
import java.util.concurrent.Executors

/** OS permission and descriptor ownership only. Rust owns media parsing/indexing. */
class OriginalMusicPlugin : FlutterPlugin, ActivityAware, PluginRegistry.NewIntentListener,
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler, PluginRegistry.ActivityResultListener {
    private lateinit var context: android.content.Context
    private lateinit var methods: MethodChannel
    private lateinit var events: EventChannel
    private var activity: ActivityPluginBinding? = null
    private var sink: EventChannel.EventSink? = null
    private val pending = ArrayDeque<Map<String, String>>()
    private val handles = mutableMapOf<String, ParcelFileDescriptor>()
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var attached = false
    private var opening = 0
    private var picker: MethodChannel.Result? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        attached = true
        methods = MethodChannel(binding.binaryMessenger, "cc.baka.music/originalMusic")
        methods.setMethodCallHandler(this)
        events = EventChannel(binding.binaryMessenger, "cc.baka.music/originalMusic/events")
        events.setStreamHandler(this)
    }
    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding
        binding.addOnNewIntentListener(this)
        binding.addActivityResultListener(this)
        accept(binding.activity.intent)
    }
    override fun onNewIntent(intent: Intent): Boolean { accept(intent); return false }
    private fun accept(intent: Intent?) {
        if (intent?.action != Intent.ACTION_VIEW ||
            intent.getBooleanExtra("cc.baka.music.originalMusicConsumed", false)) return
        val uri = intent.data ?: return
        if (uri.scheme != "content") return
        intent.putExtra("cc.baka.music.originalMusicConsumed", true)
        if (pending.size >= 16) { sink?.success(null); return }
        retainGrant(uri, intent.flags)
        pending.addLast(mapOf("id" to UUID.randomUUID().toString(), "uri" to uri.toString()))
        sink?.success(null)
    }
    private fun retainGrant(uri: Uri, flags: Int) {
        // Temporary grants remain temporary. Only the OS can grant persistence.
        if ((flags and Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION) != 0 &&
            (flags and Intent.FLAG_GRANT_READ_URI_PERMISSION) != 0) {
            val granted = flags and (Intent.FLAG_GRANT_READ_URI_PERMISSION or
                Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            try { context.contentResolver.takePersistableUriPermission(uri,
                granted) } catch (_: SecurityException) { }
        }
    }
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != 4207) return false
        val result = picker ?: return true
        picker = null
        val uri = data?.data
        if (resultCode != android.app.Activity.RESULT_OK || uri == null) {
            result.success(null); return true
        }
        retainGrant(uri, data.flags)
        result.success(uri.toString())
        return true
    }
    override fun onListen(arguments: Any?, eventSink: EventChannel.EventSink) {
        sink = eventSink
        if (pending.isNotEmpty()) eventSink.success(null)
    }
    override fun onCancel(arguments: Any?) { sink = null }
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "takePending" -> {
                val values = pending.toList(); pending.clear(); result.success(values)
            }
            "close" -> {
                handles.remove(call.argument<String>("token"))?.close()
                result.success(null)
            }
            "pick" -> {
                val host = activity?.activity
                if (host == null || picker != null) {
                    result.error("original_music_busy", null, null); return
                }
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "audio/*"
                    putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("audio/*", "application/ogg"))
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                }
                picker = result
                try { host.startActivityForResult(intent, 4207) }
                catch (_: Exception) { picker = null; result.error("original_music_unavailable", null, null) }
            }
            "open" -> open(call, result)
            else -> result.notImplemented()
        }
    }
    private fun open(call: MethodCall, result: MethodChannel.Result) {
        val raw = call.argument<String>("uri")
        val writable = call.argument<Boolean>("writable") == true
        val uri = raw?.let(Uri::parse)
        if (raw == null || raw.length > 4000 || uri?.scheme != "content" ||
            uri.authority.isNullOrEmpty() || raw.contains('\u0000')) {
            result.error("original_music_invalid_uri", null, null); return
        }
        if (handles.size + opening >= 32) {
            result.error("original_music_busy", null, null); return
        }
        opening++
        io.execute {
            var file: ParcelFileDescriptor? = null
            try {
                OriginalTreeReadAccess.requireRead(context, uri)
                if (writable && android.provider.DocumentsContract.isTreeUri(uri) &&
                    context.checkUriPermission(uri, android.os.Process.myPid(), android.os.Process.myUid(),
                        Intent.FLAG_GRANT_WRITE_URI_PERMISSION) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
                    throw SecurityException("original_music_read_only")
                }
                // rw keeps the original bytes intact until Rust has validated
                // the tag update; w/rwt would truncate at descriptor admission.
                val opened = context.contentResolver.openFileDescriptor(uri, if (writable) "rw" else "r")
                    ?: throw java.io.FileNotFoundException()
                file = opened
                // Whole, seekable resources only. No pipes, subfile offsets or copy fallback.
                if (opened.statSize < 0) throw java.io.IOException()
                var name = "音乐"
                try {
                    context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME),
                        null, null, null)?.use { cursor ->
                        if (cursor.moveToFirst()) {
                            val value = cursor.getString(0)
                            if (!value.isNullOrBlank() && value.toByteArray().size <= 1024 &&
                                !value.contains('/') && !value.contains('\\') && !value.contains('\u0000')) name = value
                        }
                    }
                } catch (_: Exception) { /* Display metadata is optional. */ }
                val token = UUID.randomUUID().toString()
                val displayName = name
                main.post {
                    opening--
                    if (!attached) { opened.close(); return@post }
                    handles[token] = opened
                    result.success(mapOf("token" to token, "fd" to opened.fd,
                        "uri" to raw, "name" to displayName))
                }
                file = null // Ownership transferred to the main-thread handle table.
            } catch (failure: Exception) {
                file?.close()
                val code = if (writable && failure is SecurityException) "original_music_read_only"
                    else if (failure is SecurityException) "original_music_permission_required"
                    else "original_music_unavailable"
                main.post { opening--; if (attached) result.error(code, null, null) }
            }
        }
    }
    override fun onDetachedFromActivityForConfigChanges() = detachActivity()
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)
    override fun onDetachedFromActivity() = detachActivity()
    private fun detachActivity() {
        activity?.removeOnNewIntentListener(this)
        activity?.removeActivityResultListener(this)
        activity = null
    }
    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        attached = false
        detachActivity()
        methods.setMethodCallHandler(null); events.setStreamHandler(null); sink = null
        picker?.error("original_music_unavailable", null, null); picker = null
        handles.values.forEach { it.close() }; handles.clear(); pending.clear()
        io.shutdown()
    }
}
