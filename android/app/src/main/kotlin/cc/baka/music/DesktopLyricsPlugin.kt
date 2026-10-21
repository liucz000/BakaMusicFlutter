package cc.baka.music

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.res.Configuration
import android.content.ComponentCallbacks
import android.graphics.PixelFormat
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.view.MotionEvent
import android.view.WindowManager
import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterTextureView
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Window plumbing only. Parsing, timing and rendering live in Rust/Flutter.
 * Owned by the audio-backed main engine, not the Activity (Back/rotation safe).
 */
class DesktopLyricsPlugin : FlutterPlugin, ComponentCallbacks {
    companion object { const val CHANNEL = "cc.baka.music/desktop_lyrics" }
    private lateinit var context: Context
    private lateinit var host: MethodChannel
    private lateinit var manager: WindowManager
    private var engine: FlutterEngine? = null
    private var overlay: MethodChannel? = null
    private var view: FlutterView? = null
    private var window: DesktopLyricWindow? = null
    private var params: WindowManager.LayoutParams? = null
    private var config: Map<*, *> = emptyMap<Any, Any>()
    private val cached = mutableMapOf<String, Any?>()
    private var presented = false
    private var ready = false
    private var playing = false
    private var interactive = true
    private var requestedHeight = 150.0
    private var requestedWidth: Double? = null
    private var horizontalAnchor = .5
    private var y = 0.0
    private var rawX = 0f
    private var rawY = 0f
    private var downX = 0f
    private var downY = 0f
    private var dragX = 0.0
    private var dragY = 0.0
    private var dragging = false
    private val prefs get() = context.getSharedPreferences("desktop_lyrics_window", Context.MODE_PRIVATE)
    private val density get() = context.resources.displayMetrics.density
    private val screenReceiver = object : BroadcastReceiver() {
        override fun onReceive(c: Context?, intent: Intent?) {
            interactive = intent?.action != Intent.ACTION_SCREEN_OFF
            host.invokeMethod("screen", interactive)
            visibility()
        }
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        manager = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
        host = MethodChannel(binding.binaryMessenger, CHANNEL)
        host.setMethodCallHandler(::handle)
        interactive = (context.getSystemService(Context.POWER_SERVICE) as PowerManager).isInteractive
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_ON); addAction(Intent.ACTION_SCREEN_OFF)
        }
        if (Build.VERSION.SDK_INT >= 33) context.registerReceiver(screenReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        else context.registerReceiver(screenReceiver, filter)
        context.registerComponentCallbacks(this)
    }

    private fun permitted() = Build.VERSION.SDK_INT < 23 || Settings.canDrawOverlays(context)
    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "permission" -> result.success(permitted())
                "requestPermission" -> {
                    context.startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                        Uri.parse("package:${context.packageName}")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    result.success(null)
                }
                "show" -> {
                    check(permitted()) { "请开启悬浮窗权限" }
                    config = call.arguments as? Map<*, *> ?: config
                    show(); updateBounds(); visibility(); result.success(null)
                }
                "hide" -> { hide(); result.success(null) }
                "resetPosition" -> {
                    prefs.edit().remove("anchorX").remove("x").remove("y").apply()
                    restorePosition(); updateBounds(); result.success(null)
                }
                "document", "settings", "snapshot" -> {
                    cached[call.method] = call.arguments
                    if (call.method == "settings") {
                        config = call.arguments as? Map<*, *> ?: config
                        updateBounds()
                    }
                    if (call.method == "snapshot") playing = (call.arguments as? Map<*, *>)?.get("playing") == true
                    if (ready) overlay?.invokeMethod(call.method, call.arguments)
                    visibility()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            hide()
            result.error("desktop_lyrics", e.message, null)
        }
    }

    private fun show() {
        if (view != null) return
        // No auto plugin registration: a render-only engine must never create
        // a second audio_service, database, or plugin runtime.
        val e = FlutterEngine(context, null, false)
        engine = e
        overlay = MethodChannel(e.dartExecutor.binaryMessenger, CHANNEL).also { channel ->
            channel.setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "ready" -> {
                            ready = true
                            sendViewport()
                            cached.forEach { (method, data) -> channel.invokeMethod(method, data) }
                            host.invokeMethod("ready", null)
                            result.success(null)
                        }
                        "resize" -> {
                            requestedHeight = (call.argument<Number>("height")?.toDouble() ?: 150.0)
                            requestedWidth = call.argument<Number>("width")?.toDouble()?.takeIf { it.isFinite() && it > 0 }
                            updateBounds(); result.success(null)
                        }
                        "present" -> {
                            presented = true
                            updateBounds()
                            result.success(null)
                        }
                        "beginDrag" -> {
                            dragging = true
                            dragX = params?.x?.toDouble() ?: 0.0
                            dragY = params?.y?.toDouble() ?: y
                            result.success(null)
                        }
                        "drag" -> {
                            // Screen-space deltas do not oscillate when the window
                            // itself moves under Flutter's local pointer coordinates.
                            horizontalAnchor = DesktopLyricGeometry.dragAnchor(screen().x,
                                params?.width ?: 0, dragX + rawX - downX, horizontalAnchor,
                                density.toDouble())
                            y = dragY + rawY - downY
                            updateBounds(); result.success(null)
                        }
                        "endDrag" -> { dragging = false; savePosition(); result.success(null) }
                        else -> host.invokeMethod(call.method, call.arguments, result)
                    }
                } catch (e: Exception) {
                    host.invokeMethod("error", e.message)
                    result.error("desktop_lyrics", e.message, null)
                }
            }
        }
        val texture = FlutterTextureView(context).apply { isOpaque = false }
        val v = FlutterView(context, texture)
        v.setOnTouchListener { _, event ->
            rawX = event.rawX; rawY = event.rawY
            if (event.actionMasked == MotionEvent.ACTION_DOWN) {
                downX = rawX; downY = rawY
            }
            false
        }
        view = v
        val w = DesktopLyricWindow(context, v)
        window = w
        v.attachToFlutterEngine(e)
        params = WindowManager.LayoutParams(
            1, 1,
            if (Build.VERSION.SDK_INT >= 26) WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
            else @Suppress("DEPRECATION") WindowManager.LayoutParams.TYPE_PHONE,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.LEFT
            if (Build.VERSION.SDK_INT >= 30) setFitInsetsTypes(0)
            if (Build.VERSION.SDK_INT >= 28) {
                layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }
        restorePosition()
        configureBounds()
        manager.addView(w, params)
        val loader = FlutterInjector.instance().flutterLoader()
        e.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "desktopLyricsMain"))
        e.lifecycleChannel.appIsResumed()
    }

    @Suppress("DEPRECATION")
    private fun screen(): android.graphics.Point = android.graphics.Point().also { manager.defaultDisplay.getRealSize(it) }
    private fun restorePosition() {
        val s = screen()
        // Migrate old screen-relative left coordinates once, without carrying
        // the old 90%-wide window's tiny horizontal travel range forward.
        val oldWidth = ((config["width"] as? Number)?.toDouble() ?: .9).coerceIn(.25, 1.0)
        horizontalAnchor = if (prefs.contains("anchorX")) prefs.getFloat("anchorX", .5f).toDouble()
            else if (prefs.contains("x")) DesktopLyricGeometry.anchor(s.x,
                (s.x * oldWidth).toInt(), prefs.getFloat("x", .05f) * s.x.toDouble(), .5)
            else .5
        y = prefs.getFloat("y", .18f) * s.y.toDouble()
    }
    private fun savePosition() {
        val s = screen()
        prefs.edit().putFloat("anchorX", horizontalAnchor.toFloat())
            .putFloat("y", (y / s.y.coerceAtLeast(1)).toFloat()).apply()
    }
    private fun configureBounds() {
        val p = params ?: return
        val s = screen()
        // TextureView stretches its last buffer when its layout size changes,
        // before Flutter can rasterize the new viewport. Keep the render surface
        // fixed across compact/expanded bounds; only the outer clip resizes.
        window?.setSurfaceSize(s.x.coerceAtLeast(1), (s.y * .75).toInt().coerceAtLeast(1))
        val oldWidth = p.width
        val oldHeight = p.height
        val width = (config["width"] as? Number)?.toDouble()?.coerceIn(.25, 1.0) ?: .9
        p.width = ((requestedWidth?.times(density)) ?: (s.x * width)).toInt().coerceIn(1, s.x.coerceAtLeast(1))
        p.height = (requestedHeight * density).toInt().coerceIn(1, (s.y * .75).toInt().coerceAtLeast(1))
        p.x = DesktopLyricGeometry.left(s.x, p.width, horizontalAnchor)
        p.y = y.coerceIn(0.0, (s.y - p.height).coerceAtLeast(0).toDouble()).toInt()
        if (dragging && (oldWidth != p.width || oldHeight != p.height)) {
            dragX = p.x.toDouble(); dragY = p.y.toDouble()
            downX = rawX; downY = rawY
        }
        val locked = config["locked"] == true
        p.flags = WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS or
            (if (locked) WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE else 0)
        // Android 12+ blocks touches under opaque untrusted overlay windows.
        // Window alpha <= .8 preserves pass-through when locked.
        p.alpha = if (!presented) 0f else if (locked) .8f else 1f
    }
    private fun updateBounds() {
        val v = window ?: return
        configureBounds()
        if (v.isAttachedToWindow) manager.updateViewLayout(v, params)
    }
    private fun visibility() {
        val visible = interactive && !(config["hideWhenPaused"] == true && !playing)
        window?.visibility = if (visible) View.VISIBLE else View.GONE
        if (visible) engine?.lifecycleChannel?.appIsResumed()
        else engine?.lifecycleChannel?.appIsPaused()
    }
    private fun hide() {
        ready = false
        presented = false
        window?.let { w ->
            if (w.isAttachedToWindow) manager.removeViewImmediate(w)
        }
        view?.detachFromFlutterEngine()
        window = null; view = null; params = null
        overlay?.setMethodCallHandler(null); overlay = null
        engine?.destroy(); engine = null
        cached.clear()
        requestedWidth = null; requestedHeight = 150.0; dragging = false
    }
    private fun sendViewport() {
        if (ready) overlay?.invokeMethod("viewport", mapOf("width" to screen().x / density.toDouble()))
    }
    override fun onConfigurationChanged(newConfig: Configuration) {
        restorePosition(); updateBounds(); sendViewport()
    }
    override fun onLowMemory() { engine?.systemChannel?.sendMemoryPressureWarning() }
    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        hide()
        host.setMethodCallHandler(null)
        context.unregisterReceiver(screenReceiver)
        context.unregisterComponentCallbacks(this)
    }
}
