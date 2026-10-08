package cc.baka.music

import android.app.Activity
import android.content.Intent
import android.database.Cursor
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.util.UUID
import java.util.concurrent.Executors

/** OS grants/cursor access only; original media parsing and indexing stay in Rust. */
class DocumentTreePlugin : FlutterPlugin, ActivityAware,
    MethodChannel.MethodCallHandler, PluginRegistry.ActivityResultListener {
    private lateinit var context: android.content.Context
    private lateinit var channel: MethodChannel
    private var activity: ActivityPluginBinding? = null
    private var picker: MethodChannel.Result? = null
    @Volatile private var attached = false
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val sessions = mutableMapOf<String, Scan>() // I/O executor only.
    private data class Folder(val id: String, val relative: String, val depth: Int)
    private class Scan(val tree: Uri, root: String) {
        val pending = ArrayDeque<Folder>().apply { add(Folder(root, "", 0)) }
        val visited = mutableSetOf(root)
        var folder: Folder? = null
        var cursor: Cursor? = null
        var directoryGate: DocumentTreeDirectoryGate? = null
        var sequence = 0L
        var cached: Map<String, Any>? = null
        var failed = false
        fun close() { cursor?.close(); cursor = null; directoryGate = null; pending.clear() }
    }
    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        attached = true
        channel = MethodChannel(binding.binaryMessenger, "cc.baka.music/documentTree")
        channel.setMethodCallHandler(this)
    }
    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding; binding.addActivityResultListener(this)
    }
    private fun detachActivity() {
        activity?.removeActivityResultListener(this); activity = null
    }
    override fun onDetachedFromActivityForConfigChanges() = detachActivity()
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)
    override fun onDetachedFromActivity() {
        detachActivity(); picker?.success(null); picker = null
    }
    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        attached = false; channel.setMethodCallHandler(null)
        io.execute { sessions.values.forEach { it.close() }; sessions.clear() }
        io.shutdown()
    }
    private fun tree(raw: String?): Uri {
        require(raw != null && raw.length <= 4000 && !raw.contains('\u0000'))
        val uri = Uri.parse(raw)
        require(uri.scheme == "content" && !uri.authority.isNullOrEmpty() && DocumentsContract.isTreeUri(uri))
        OriginalTreeReadAccess.requireRead(context, uri)
        return uri
    }
    private fun name(value: String?): String {
        require(!value.isNullOrBlank() && value.toByteArray().size <= 1024 &&
            !value.contains('/') && !value.contains('\\') && !value.contains('\u0000'))
        return value
    }
    private fun probe(uri: Uri): Map<String, String> {
        val document = DocumentsContract.buildDocumentUriUsingTree(uri, DocumentsContract.getTreeDocumentId(uri))
        val result = context.contentResolver.query(document,
            arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME, DocumentsContract.Document.COLUMN_MIME_TYPE),
            null, null, null) ?: throw java.io.FileNotFoundException()
        result.use {
            if (!it.moveToFirst()) throw java.io.FileNotFoundException()
            if (it.getString(1) != DocumentsContract.Document.MIME_TYPE_DIR) throw java.io.IOException()
            return mapOf("uri" to uri.toString(), "label" to name(it.getString(0)))
        }
    }
    private fun execute(result: MethodChannel.Result, operation: () -> Any?) {
        io.execute {
            try {
                val value = operation()
                main.post { if (attached) result.success(value) }
            } catch (_: SecurityException) {
                main.post { if (attached) result.error("original_music_permission_required", null, null) }
            } catch (_: Exception) {
                main.post { if (attached) result.error("original_music_unavailable", null, null) }
            }
        }
    }
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pick" -> {
                val host = activity?.activity
                if (host == null || picker != null) { result.error("original_music_busy", null, null); return }
                picker = result
                try {
                    host.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or Intent.FLAG_GRANT_PREFIX_URI_PERMISSION)
                        putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                    }, 4208)
                } catch (_: Exception) { picker = null; result.error("original_music_unavailable", null, null) }
            }
            "probe" -> execute(result) { probe(tree(call.argument<String>("uri"))) }
            "siblings" -> execute(result) {
                val root = tree(call.argument<String>("uri"))
                val parent = call.argument<String>("parentUri") ?: throw IllegalArgumentException()
                require(parent.startsWith("$root/document/") && parent.length <= 4000)
                val document = Uri.parse(parent)
                require(DocumentsContract.getTreeDocumentId(document) == DocumentsContract.getTreeDocumentId(root))
                val children = DocumentsContract.buildChildDocumentsUriUsingTree(root,
                    DocumentsContract.getDocumentId(document))
                val cursor = context.contentResolver.query(children, arrayOf(
                    DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                    DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                    DocumentsContract.Document.COLUMN_MIME_TYPE), null, null, null)
                    ?: throw java.io.FileNotFoundException()
                val entries = mutableListOf<Map<String, String>>()
                cursor.use {
                    var examined = 0
                    while (it.moveToNext()) {
                        if (++examined > 16384) throw java.io.IOException()
                        if (it.getString(2) != DocumentsContract.Document.MIME_TYPE_DIR) {
                            val id = it.getString(0) ?: throw java.io.IOException()
                            entries.add(mapOf("name" to name(it.getString(1)), "uri" to
                                DocumentsContract.buildDocumentUriUsingTree(root, id).toString()))
                        }
                    }
                }
                entries
            }
            "start" -> execute(result) {
                if (sessions.isNotEmpty()) throw IllegalStateException()
                val uri = tree(call.argument<String>("uri")); probe(uri)
                val token = UUID.randomUUID().toString()
                sessions[token] = Scan(uri, DocumentsContract.getTreeDocumentId(uri))
                token
            }
            "step" -> execute(result) {
                val scan = sessions[call.argument<String>("token")] ?: throw IllegalStateException()
                val sequence = call.argument<String>("sequence")?.toLongOrNull() ?: throw IllegalStateException()
                OriginalTreeReadAccess.requireRead(context, scan.tree)
                if (scan.failed) throw java.io.IOException()
                if (sequence == scan.sequence - 1 && scan.cached != null) return@execute scan.cached
                if (sequence != scan.sequence) throw IllegalStateException()
                try {
                    val value = step(scan)
                    scan.cached = value
                    scan.sequence = Math.addExact(scan.sequence, 1)
                    value
                } catch (error: Exception) {
                    // A cursor may already have advanced. Never resume midway
                    // and call that a complete scan after an enumeration error.
                    scan.failed = true; scan.close(); throw error
                }
            }
            "release" -> execute(result) { sessions.remove(call.argument<String>("token"))?.close(); null }
            else -> result.notImplemented()
        }
    }
    private fun step(scan: Scan): Map<String, Any> {
        val entries = mutableListOf<Map<String, String>>()
        var examined = 0
        var queried = 0
        while (entries.size < 8 && examined < 128 && queried < 8) {
            if (scan.cursor == null) {
                if (scan.pending.isEmpty()) break
                queried++
                val folder = scan.pending.removeFirst(); scan.folder = folder
                val children = DocumentsContract.buildChildDocumentsUriUsingTree(scan.tree, folder.id)
                scan.cursor = context.contentResolver.query(children, arrayOf(
                    DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                    DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                    DocumentsContract.Document.COLUMN_MIME_TYPE), null, null, null)
                    ?: throw java.io.FileNotFoundException()
                scan.directoryGate = DocumentTreeDirectoryGate()
            }
            val cursor = scan.cursor!!
            val gate = scan.directoryGate!!
            if (gate.state == DocumentTreeDirectoryGate.State.Checking) {
                val state = gate.advance(128 - examined,
                    nextName = {
                        if (cursor.moveToNext()) { examined++; name(cursor.getString(1)) } else null
                    },
                    rewind = { cursor.moveToPosition(-1) })
                if (state == DocumentTreeDirectoryGate.State.Checking) break
                if (state == DocumentTreeDirectoryGate.State.Ignored) {
                    cursor.close(); scan.cursor = null; scan.directoryGate = null
                    continue
                }
                // Yield if preflight consumed the row budget. Emit only after
                // the entire directory has been checked for a late .nomedia.
                if (examined >= 128) break
            }
            if (!cursor.moveToNext()) {
                cursor.close(); scan.cursor = null; scan.directoryGate = null; continue
            }
            examined++
            val id = cursor.getString(0) ?: throw java.io.IOException()
            val display = name(cursor.getString(1))
            val folder = scan.folder!!
            if (cursor.getString(2) == DocumentsContract.Document.MIME_TYPE_DIR) {
                // Media browsing must not descend into thumbnail/cache folders.
                if (display.startsWith(".")) continue
                if (scan.visited.add(id)) {
                    if (scan.visited.size > 4096 || folder.depth >= 64) throw java.io.IOException()
                    val relative = if (folder.relative.isEmpty()) display else "${folder.relative}/$display"
                    if (relative.toByteArray().size > 4096) throw java.io.IOException()
                    scan.pending.add(Folder(id, relative, folder.depth + 1))
                }
            } else {
                entries.add(mapOf(
                    "uri" to DocumentsContract.buildDocumentUriUsingTree(scan.tree, id).toString(),
                    "name" to display,
                    "parentUri" to DocumentsContract.buildDocumentUriUsingTree(scan.tree, folder.id).toString(),
                    "relativeDirectory" to folder.relative))
            }
        }
        return mapOf("entries" to entries, "complete" to (scan.cursor == null && scan.pending.isEmpty()))
    }
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != 4208) return false
        val result = picker ?: return true; picker = null
        val raw = data?.data
        if (resultCode != Activity.RESULT_OK || raw == null) { result.success(null); return true }
        execute(result) {
            val uri = tree(raw.toString())
            if (data.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION != 0 && data.flags and Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION != 0) {
                try { context.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION) } catch (_: SecurityException) { }
            }
            probe(uri)
        }
        return true
    }
}
