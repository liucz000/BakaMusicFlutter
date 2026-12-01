package cc.baka.music

import android.os.Build
import android.os.Environment
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Read-only storage metadata needed before a playback engine has an Activity. */
class DownloadStoragePlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private var channel: MethodChannel? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, "cc.baka.music/downloadStorage").also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "downloadStorageInfo" -> result.success(mapOf(
                "music" to Environment.getExternalStoragePublicDirectory(
                    Environment.DIRECTORY_MUSIC
                ).absolutePath,
                "sdk" to Build.VERSION.SDK_INT,
            ))
            else -> result.notImplemented()
        }
    }
}
