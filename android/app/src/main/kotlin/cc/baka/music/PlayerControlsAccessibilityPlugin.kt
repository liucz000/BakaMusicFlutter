package cc.baka.music

import android.content.Context
import android.view.accessibility.AccessibilityManager
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/** Keep controls available for touch exploration, not every automation service. */
class PlayerControlsAccessibilityPlugin : FlutterPlugin, EventChannel.StreamHandler {
    private lateinit var manager: AccessibilityManager
    private var channel: EventChannel? = null
    private var stateChannel: MethodChannel? = null
    private var listener: AccessibilityManager.TouchExplorationStateChangeListener? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        manager = binding.applicationContext.getSystemService(Context.ACCESSIBILITY_SERVICE) as AccessibilityManager
        channel = EventChannel(binding.binaryMessenger, "cc.baka.music/player_controls_accessibility").also {
            it.setStreamHandler(this)
        }
        stateChannel = MethodChannel(binding.binaryMessenger, "cc.baka.music/player_controls_accessibility_state").also {
            it.setMethodCallHandler { call, result ->
                if (call.method == "isTouchExplorationEnabled") result.success(manager.isTouchExplorationEnabled)
                else result.notImplemented()
            }
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        stopListening()
        val callback = AccessibilityManager.TouchExplorationStateChangeListener { enabled ->
            events.success(enabled)
        }
        listener = callback
        manager.addTouchExplorationStateChangeListener(callback)
        events.success(manager.isTouchExplorationEnabled)
    }

    override fun onCancel(arguments: Any?) {
        stopListening()
    }

    private fun stopListening() {
        listener?.let { manager.removeTouchExplorationStateChangeListener(it) }
        listener = null
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        stopListening()
        channel?.setStreamHandler(null)
        channel = null
        stateChannel?.setMethodCallHandler(null)
        stateChannel = null
    }
}
