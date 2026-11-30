package cc.baka.music

import android.content.Intent
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry

/** Retains launcher shortcut actions until the restored workspace can consume them. */
class SearchLinkPlugin : FlutterPlugin, ActivityAware, PluginRegistry.NewIntentListener,
    MethodChannel.MethodCallHandler {
    private companion object {
        const val CONSUMED = "cc.baka.music.searchLinkConsumed"
        const val MAX_PENDING = 16
        const val ACTION_SHORTCUT = "cc.baka.music.action.SHORTCUT"
        val TARGETS = setOf("search", "favorites", "history", "settings")
            .map { "bakamusic://$it" }.toSet()
    }

    private var methods: MethodChannel? = null
    private var activity: ActivityPluginBinding? = null
    private val pending = ArrayDeque<String>()

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methods = MethodChannel(binding.binaryMessenger, "cc.baka.music/search_links").also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding
        binding.addOnNewIntentListener(this)
        accept(binding.activity.intent)
    }

    override fun onNewIntent(intent: Intent): Boolean = accept(intent)

    private fun accept(intent: Intent?): Boolean {
        if (intent?.action != ACTION_SHORTCUT) return false
        val raw = intent.data?.toString() ?: return false
        // Shortcuts carry only an exact destination. Public URI routing and
        // search parameters require their own admission contract.
        if (raw !in TARGETS) return false
        // The Activity's initial Intent survives configuration changes and engine
        // reattachment. Mark the delivery, rather than deduplicating URI values:
        // two deliberate launches of the same search must both work.
        if (intent.getBooleanExtra(CONSUMED, false)) return true
        intent.putExtra(CONSUMED, true)
        if (pending.size == MAX_PENDING) pending.removeFirst()
        pending.addLast(raw)
        methods?.invokeMethod("linksChanged", null)
        return true
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "takePending" -> result.success(if (pending.isEmpty()) null else pending.removeFirst())
            else -> result.notImplemented()
        }
    }

    override fun onDetachedFromActivityForConfigChanges() = detachActivity()
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) =
        onAttachedToActivity(binding)
    override fun onDetachedFromActivity() = detachActivity()

    private fun detachActivity() {
        activity?.removeOnNewIntentListener(this)
        activity = null
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        detachActivity()
        methods?.setMethodCallHandler(null)
        methods = null
        pending.clear()
    }
}
