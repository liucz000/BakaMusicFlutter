package cc.baka.music

import android.app.AppOpsManager
import android.os.Process
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.drawable.Icon
import android.os.Build
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Arbitrary photos belong to pinned shortcuts, not runtime package resources.
 * Rust has already normalized the PNG; Android only adapts it to the launcher.
 */
class AppIconPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var context: Context
    private var channel: MethodChannel? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "cc.baka.music/app_icon").also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "pinShortcut") {
            result.notImplemented()
            return
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            result.success("unavailable")
            return
        }
        try {
            val manager = context.getSystemService(ShortcutManager::class.java)
            if (manager == null || !manager.isRequestPinShortcutSupported) {
                result.success("unavailable")
                return
            }
            // MIUI/HyperOS can accept a pin request while silently blocking it.
            // Read only: never change the user's permission choice.
            if (isShortcutPermissionDenied()) {
                result.success("permission_denied")
                return
            }
            val bytes = call.argument<ByteArray>("png")
            require(bytes != null && bytes.isNotEmpty() && bytes.size <= 2 * 1024 * 1024)
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
            require(bounds.outMimeType == "image/png" &&
                bounds.outWidth in 1..2048 && bounds.outHeight in 1..2048)

            // Keep the Binder parcel small, including on high-density launchers.
            val edge = minOf(192, manager.iconMaxWidth, manager.iconMaxHeight).coerceAtLeast(1)
            val options = BitmapFactory.Options()
            while (bounds.outWidth / (options.inSampleSize.coerceAtLeast(1) * 2) >= edge &&
                bounds.outHeight / (options.inSampleSize.coerceAtLeast(1) * 2) >= edge) {
                options.inSampleSize = options.inSampleSize.coerceAtLeast(1) * 2
            }
            val decoded = requireNotNull(BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options))
            val bitmap = Bitmap.createScaledBitmap(decoded, edge, edge, true)
            try {
                val shortcut = ShortcutInfo.Builder(context, SHORTCUT_ID)
                    .setShortLabel("BakaMusic")
                    .setLongLabel("BakaMusic")
                    .setIcon(Icon.createWithBitmap(bitmap))
                    .setIntent(Intent.makeMainActivity(ComponentName(context, MainActivity::class.java)))
                    .build()
                val pinned = manager.pinnedShortcuts.any { it.id == SHORTCUT_ID }
                if (pinned) {
                    // Updating an existing pinned shortcut is a complete
                    // operation. A second pin request can make HyperOS drop
                    // the icon refresh after updateShortcuts succeeds.
                    result.success(
                        if (manager.updateShortcuts(listOf(shortcut))) "updated"
                        else "rate_limited",
                    )
                    return
                }

                val requested = manager.requestPinShortcut(shortcut, null)
                if (requested) {
                    result.success("requested")
                    return
                }

                // A few OEM launchers report that pinning is unsupported while
                // still handling the legacy install broadcast. This is also a
                // useful compatibility path for Android containers used by ADB.
                context.sendBroadcast(
                    Intent("com.android.launcher.action.INSTALL_SHORTCUT").apply {
                        putExtra(Intent.EXTRA_SHORTCUT_NAME, "BakaMusic")
                        putExtra(
                            Intent.EXTRA_SHORTCUT_INTENT,
                            Intent.makeMainActivity(
                                ComponentName(context, MainActivity::class.java),
                            ),
                        )
                        putExtra(Intent.EXTRA_SHORTCUT_ICON, bitmap)
                        putExtra("duplicate", false)
                    },
                )
                result.success("requested")
            } finally {
                if (bitmap !== decoded) bitmap.recycle()
                decoded.recycle()
            }
        } catch (_: Exception) {
            // No photo paths, payloads or system diagnostics cross this channel.
            result.error("app_icon_shortcut", "Desktop icon operation failed", null)
        }
    }

    private fun isShortcutPermissionDenied(): Boolean {
        if (!Build.MANUFACTURER.equals("Xiaomi", ignoreCase = true)) return false
        return try {
            val ops = context.getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
            // OEM extension also used by Telegram's XiaomiUtilities.
            // Hidden API access may be restricted; unknown means use the normal API.
            val check = AppOpsManager::class.java.getMethod(
                "checkOpNoThrow", Int::class.javaPrimitiveType,
                Int::class.javaPrimitiveType, String::class.java,
            )
            val mode = check.invoke(ops, 10017, Process.myUid(), context.packageName) as Int
            mode == AppOpsManager.MODE_IGNORED || mode == AppOpsManager.MODE_ERRORED
        } catch (_: Exception) {
            false
        }
    }

    private companion object {
        const val SHORTCUT_ID = "baka_music_custom_icon"
    }
}
