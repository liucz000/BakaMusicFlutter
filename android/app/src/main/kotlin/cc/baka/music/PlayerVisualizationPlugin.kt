package cc.baka.music

import android.Manifest
import android.content.pm.PackageManager
import android.media.audiofx.Visualizer
import android.os.Handler
import android.os.Looper
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel

/** Output-session FFT only: never opens AudioRecord or a microphone input. */
class PlayerVisualizationPlugin : FlutterPlugin, EventChannel.StreamHandler {
    private var binding: FlutterPlugin.FlutterPluginBinding? = null
    private var channel: EventChannel? = null
    private var visualizer: Visualizer? = null
    private val main = Handler(Looper.getMainLooper())
    private var generation = 0

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        this.binding = binding
        channel = EventChannel(binding.binaryMessenger, "cc.baka.music/visualization")
            .also { it.setStreamHandler(this) }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        release()
        val context = binding?.applicationContext ?: return
        val session = ((arguments as? Map<*, *>)?.get("session") as? Number)?.toInt() ?: 0
        val style = ((arguments as? Map<*, *>)?.get("style") as? Number)?.toInt() ?: 0
        if (session <= 0) {
            events.error("session_unavailable", "Playback audio is not ready", null)
            return
        }
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) !=
            PackageManager.PERMISSION_GRANTED) {
            events.error("permission_required", "Audio visualization permission is required", null)
            return
        }
        val token = generation
        try {
            val capture = Visualizer(session)
            visualizer = capture
            capture.captureSize = Visualizer.getCaptureSizeRange()[1].coerceAtMost(if (style == 4) 512 else 1024)
            capture.scalingMode = Visualizer.SCALING_MODE_NORMALIZED
            val status = capture.setDataCaptureListener(object : Visualizer.OnDataCaptureListener {
                override fun onWaveFormDataCapture(v: Visualizer, data: ByteArray, rate: Int) = Unit
                override fun onFftDataCapture(v: Visualizer, data: ByteArray, rate: Int) {
                    // Android reuses its callback array. Copy before crossing threads.
                    val bytes = data.copyOf()
                    main.post {
                        if (token == generation) {
                            events.success(mapOf("fft" to bytes, "sampleRate" to rate / 1000))
                        }
                    }
                }
            }, Visualizer.getMaxCaptureRate().coerceAtMost(if (style == 4) 20_000 else 60_000), false, true)
            check(status == Visualizer.SUCCESS) { "FFT callback unavailable" }
            capture.enabled = true
        } catch (_: RuntimeException) {
            release()
            events.error("capture_unavailable", "Audio visualization is unavailable for this output", null)
        }
    }

    override fun onCancel(arguments: Any?) = release()

    private fun release() {
        generation++
        main.removeCallbacksAndMessages(null)
        visualizer?.let {
            runCatching { it.enabled = false }
            runCatching { it.release() }
        }
        visualizer = null
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        release()
        channel?.setStreamHandler(null)
        channel = null
        this.binding = null
    }
}
