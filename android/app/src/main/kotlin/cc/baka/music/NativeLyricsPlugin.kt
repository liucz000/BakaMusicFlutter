package cc.baka.music

import android.os.Handler
import android.os.Looper
import android.view.Surface
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.util.concurrent.Executors

/** Texture ownership only. Rust owns all text layout and pixel composition. */
class NativeLyricsPlugin : FlutterPlugin {
    companion object {
        init { System.loadLibrary("baka_ffi") }
        @JvmStatic private external fun nativeDraw(
            id: Long, surface: Surface, time: Double, dim: Long, bright: Long,
            amplitude: Double, activity: Double
        ): Int
    }
    private data class Frame(val id: Long, val time: Double, val dim: Long,
        val bright: Long, val amplitude: Double, val activity: Double)
    private class Entry(val texture: TextureRegistry.SurfaceTextureEntry) {
        val surface = Surface(texture.surfaceTexture())
        var pending: Frame? = null
        var running = false
        var awaitingConsumption = false
        var closed = false
        var consumed = false
        var readyResult: MethodChannel.Result? = null
    }
    private lateinit var registry: TextureRegistry
    private lateinit var channel: MethodChannel
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val entries = mutableMapOf<Long, Entry>()

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        registry = binding.textureRegistry
        channel = MethodChannel(binding.binaryMessenger, "cc.baka.music/native_lyrics")
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "create" -> {
                    val texture = registry.createSurfaceTexture()
                    val width = call.argument<Int>("width") ?: 1
                    val height = call.argument<Int>("height") ?: 1
                    texture.surfaceTexture().setDefaultBufferSize(width, height)
                    val entry = Entry(texture)
                    texture.setOnFrameConsumedListener {
                        synchronized(entry) {
                            entry.awaitingConsumption = false
                            if (!entry.consumed) android.util.Log.d("BakaLyrics", "first-consumed engine=${System.identityHashCode(this)} texture=${texture.id()}")
                            entry.consumed = true
                            entry.readyResult?.let { reply -> main.post { reply.success(null) } }
                            entry.readyResult = null
                            schedule(entry)
                        }
                    }
                    entries[texture.id()] = entry
                    android.util.Log.d("BakaLyrics", "create engine=${System.identityHashCode(this)} texture=${texture.id()} live=${entries.size}")
                    // Publish only a primed texture. Flutter samples an empty
                    // external texture as opaque black on some render backends.
                    fun n(key: String) = call.argument<Number>(key) ?: 0
                    val first = Frame(n("scene").toLong(), n("time").toDouble(),
                        n("dim").toLong(), n("bright").toLong(),
                        n("amplitude").toDouble(), n("activity").toDouble())
                    synchronized(entry) { entry.running = true; entry.awaitingConsumption = true }
                    worker.execute {
                        val code = nativeDraw(first.id, entry.surface, first.time,
                            first.dim, first.bright, first.amplitude, first.activity)
                        synchronized(entry) { entry.running = false }
                        main.post {
                            if (code == 0 && !entry.closed) {
                                result.success(texture.id())
                            } else {
                                entries.remove(texture.id())?.let { close(it) }
                                result.error("native_lyrics", "First frame failed: $code", null)
                            }
                        }
                    }
                }
                "awaitConsumed" -> {
                    val entry = entries[call.argument<Number>("texture")?.toLong()]
                    if (entry == null) result.error("native_lyrics", "Texture closed", null)
                    else synchronized(entry) {
                        if (entry.consumed) result.success(null)
                        else entry.readyResult = result
                    }
                }
                "frame" -> {
                    val entry = entries[call.argument<Number>("texture")?.toLong()]
                    if (entry == null) { result.success(null); return@setMethodCallHandler }
                    fun n(key: String) = call.argument<Number>(key) ?: 0
                    val frame = Frame(n("scene").toLong(), n("time").toDouble(),
                        n("dim").toLong(), n("bright").toLong(),
                        n("amplitude").toDouble(), n("activity").toDouble())
                    synchronized(entry) {
                        entry.pending = frame
                        schedule(entry)
                    }
                    result.success(null)
                }
                "dispose" -> {
                    entries.remove(call.argument<Number>("texture")?.toLong())?.let { close(it) }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }
    // Called under the entry monitor. An offscreen/unconsumed texture must not
    // fill its buffer queue and block other lyric surfaces on the worker.
    private fun schedule(entry: Entry) {
        if (!entry.running && !entry.closed && !entry.awaitingConsumption && entry.pending != null) {
            entry.running = true
            worker.execute { draw(entry) }
        }
    }
    private fun draw(entry: Entry) {
        // One pending frame per texture. Fast clocks never grow a frame queue.
        val frame = synchronized(entry) {
            if (entry.closed) null else entry.pending.also {
                entry.pending = null
                entry.awaitingConsumption = it != null
            }
        }
        if (frame != null) {
            val code = nativeDraw(frame.id, entry.surface, frame.time, frame.dim,
                frame.bright, frame.amplitude, frame.activity)
            if (code != 0) {
                synchronized(entry) { entry.awaitingConsumption = false }
                if (code != -1) main.post {
                    if (!entry.closed) {
                        android.util.Log.e("BakaLyrics", "Native surface draw failed: $code")
                        channel.invokeMethod("renderError", mapOf("texture" to entry.texture.id(), "code" to code))
                    }
                }
            }
        }
        synchronized(entry) {
            entry.running = false
            schedule(entry)
        }
    }
    private fun close(entry: Entry) {
        android.util.Log.d("BakaLyrics", "dispose engine=${System.identityHashCode(this)} texture=${entry.texture.id()}")
        synchronized(entry) {
            entry.closed = true; entry.pending = null
            entry.readyResult?.error("native_lyrics", "Texture closed", null)
            entry.readyResult = null
        }
        // Abandon the consumer before engine detachment; this also unblocks
        // any native buffer acquisition while the worker finishes its frame.
        entry.texture.release()
        worker.execute {
            entry.surface.release()
        }
    }
    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        entries.values.forEach { close(it) }
        entries.clear()
        worker.shutdown()
    }
}
