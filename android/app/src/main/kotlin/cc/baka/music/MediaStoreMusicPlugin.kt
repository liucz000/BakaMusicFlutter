package cc.baka.music

import android.Manifest
import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager
import android.database.Cursor
import android.database.ContentObserver
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.net.Uri
import android.provider.MediaStore
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.EventChannel
import java.util.UUID
import java.util.concurrent.Executors

/** OS media cursors only. No recursive SAF queries or per-song opens during scan. */
class MediaStoreMusicPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var context: Context
    private lateinit var channel: MethodChannel
    private lateinit var changes: EventChannel
    private var observer: ContentObserver? = null
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    @Volatile private var attached = false
    private val scans = mutableMapOf<String, Scan>() // I/O executor only.
    private class Scan(val volumes: List<String>) {
        var volume = 0
        var cursor: Cursor? = null
        var sequence = 0L
        var cached: Map<String, Any>? = null
        var failed = false
        fun close() { cursor?.close(); cursor = null }
    }
    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        attached = true
        channel = MethodChannel(binding.binaryMessenger, "cc.baka.music/mediaStore")
        channel.setMethodCallHandler(this)
        changes = EventChannel(binding.binaryMessenger, "cc.baka.music/mediaStoreChanges")
        changes.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                stopWatching()
                val watcher = object : ContentObserver(main) {
                    override fun onChange(selfChange: Boolean) { events.success(true) }
                }
                try {
                    context.contentResolver.registerContentObserver(
                        MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, true, watcher)
                    observer = watcher
                } catch (_: Exception) {
                    events.error("original_music_unavailable", null, null)
                }
            }
            override fun onCancel(arguments: Any?) { stopWatching() }
        })
    }
    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        attached = false
        channel.setMethodCallHandler(null)
        stopWatching()
        changes.setStreamHandler(null)
        io.execute { scans.values.forEach { it.close() }; scans.clear() }
        io.shutdown()
    }
    private fun stopWatching() {
        observer?.let { context.contentResolver.unregisterContentObserver(it) }
        observer = null
    }
    private fun available(): Boolean {
        val permission = if (Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_AUDIO
            else Manifest.permission.READ_EXTERNAL_STORAGE
        return context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED ||
            (Build.VERSION.SDK_INT >= 30 && Environment.isExternalStorageManager())
    }
    private fun volumes(): List<String> = if (Build.VERSION.SDK_INT >= 29)
        MediaStore.getExternalVolumeNames(context).sorted() else listOf("external")

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        io.execute {
            try {
                val value: Any? = when (call.method) {
                    "probe" -> mapOf("available" to available(), "sdk" to Build.VERSION.SDK_INT)
                    "snapshot" -> {
                        if (!available()) throw SecurityException()
                        // Generation is a provider counter, not a song-count heuristic.
                        // Older providers safely fall back to bounded enumeration.
                        if (Build.VERSION.SDK_INT < 30) null else {
                            val mounted = volumes()
                            val stamps = mounted.map { volume ->
                                listOf(volume, MediaStore.getVersion(context, volume),
                                    MediaStore.getGeneration(context, volume).toString())
                            }
                            check(mounted == volumes())
                            stamps
                        }
                    }
                    "start" -> {
                        if (!available()) throw SecurityException()
                        check(scans.isEmpty())
                        val token = UUID.randomUUID().toString()
                        scans[token] = Scan(volumes())
                        token
                    }
                    "originals" -> {
                        if (!available()) throw SecurityException()
                        check(scans.containsKey(call.argument<String>("token")))
                        val entries = call.argument<List<Map<String, Any>>>("entries") ?: error("invalid_originals")
                        check(entries.size <= 128)
                        entries.mapNotNull { original(it) }
                    }
                    "step" -> {
                        if (!available()) throw SecurityException()
                        val scan = scans[call.argument<String>("token")] ?: error("scan_released")
                        check(!scan.failed)
                        val sequence = call.argument<String>("sequence")?.toLongOrNull()
                        try {
                            // A removed volume must never be reported as a complete empty scan.
                            check(scan.volumes == volumes())
                            if (sequence == scan.sequence - 1 && scan.cached != null) scan.cached
                            else {
                                check(sequence == scan.sequence)
                                val batch = step(scan)
                                scan.cached = batch
                                scan.sequence = Math.addExact(scan.sequence, 1)
                                batch
                            }
                        } catch (failure: Exception) {
                            scan.failed = true; scan.close(); throw failure
                        }
                    }
                    "release" -> { scans.remove(call.argument<String>("token"))?.close(); null }
                    else -> { main.post { if (attached) result.notImplemented() }; return@execute }
                }
                main.post { if (attached) result.success(value) }
            } catch (failure: Exception) {
                val code = if (failure is SecurityException) "original_music_permission_required"
                    else "original_music_unavailable"
                main.post { if (attached) result.error(code, null, null) }
            }
        }
    }
    /** Ask the providers for correspondence. Never decode a SAF URI into a path. */
    private fun original(entry: Map<String, Any>): Map<String, Any>? {
        val locator = entry["locator"] as? String ?: return null
        val asset = entry["assetId"] as? String ?: return null
        val resolver = context.contentResolver
        return try {
            val document = Uri.parse(locator)
            val media = if (document.scheme == "content") {
                if (Build.VERSION.SDK_INT < 29) return null
                MediaStore.getMediaUri(context, document) ?: return null
            } else {
                if (!locator.startsWith("/")) return null
                resolver.query(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, arrayOf("_id"),
                    "_data=?", arrayOf(locator), null)?.use { c ->
                    if (!c.moveToFirst()) return null
                    ContentUris.withAppendedId(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,c.getLong(0))
                } ?: return null
            }
            val columns = mutableListOf("_id","_size","date_modified")
            if (Build.VERSION.SDK_INT >= 29) columns.add("volume_name")
            resolver.query(media,columns.toTypedArray(),null,null,null)?.use { c ->
                if (!c.moveToFirst() || c.isNull(1) || c.isNull(2)) return null
                val volume = if (Build.VERSION.SDK_INT >= 29) c.getString(3) else "external"
                if (volume == null || volume == "internal") return null
                mapOf("assetId" to asset,"locator" to locator,
                    "mediaUri" to ContentUris.withAppendedId(MediaStore.Audio.Media.getContentUri(volume),c.getLong(0)).toString(),
                    "size" to c.getLong(1),"modifiedMs" to Math.multiplyExact(c.getLong(2),1000))
            }
        } catch (_: Exception) {
            // An unmappable/deleted document remains independent, never guessed.
            null
        }
    }
    private fun step(scan: Scan): Map<String, Any> {
        val entries = mutableListOf<Map<String, Any?>>()
        while (entries.size < 128 && scan.volume < scan.volumes.size) {
            val collection = MediaStore.Audio.Media.getContentUri(scan.volumes[scan.volume])
            if (scan.cursor == null) {
                val columns = mutableListOf("_id", "_display_name", "_size", "date_modified",
                    "title", "artist", "album", "duration")
                columns.add(if (Build.VERSION.SDK_INT >= 29) "relative_path" else "_data")
                // Do not filter IS_MUSIC, duration, or folder: those hide valid recordings/songs.
                scan.cursor = context.contentResolver.query(collection, columns.toTypedArray(),
                    null, null, "_id ASC") ?: throw java.io.IOException()
            }
            val cursor = scan.cursor!!
            if (!cursor.moveToNext()) {
                scan.close(); scan.volume++; continue
            }
            fun text(index: Int): String? = if (cursor.isNull(index)) null else cursor.getString(index)
            val parent = text(8).orEmpty().let {
                if (Build.VERSION.SDK_INT >= 29) it.trimEnd('/') else it.substringBeforeLast('/', "").trimStart('/')
            }
            entries.add(mapOf(
                "uri" to ContentUris.withAppendedId(collection, cursor.getLong(0)).toString(),
                "name" to text(1), "size" to cursor.getLong(2).coerceAtLeast(0),
                "modifiedMs" to if (cursor.isNull(3)) null else Math.multiplyExact(cursor.getLong(3), 1000),
                "title" to text(4), "artist" to text(5), "album" to text(6),
                "durationMs" to if (cursor.isNull(7)) null else cursor.getLong(7),
                "volume" to scan.volumes[scan.volume], "relativeDirectory" to parent))
        }
        if (!available()) throw SecurityException()
        check(scan.volumes == volumes())
        return mapOf("entries" to entries, "complete" to (scan.volume == scan.volumes.size))
    }
}
