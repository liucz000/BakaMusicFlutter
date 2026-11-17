package cc.baka.music

import android.app.Activity
import android.content.Intent
import android.database.Cursor
import android.net.Uri
import android.provider.DocumentsContract
import android.os.Environment
import android.os.storage.StorageManager
import java.io.File
import android.provider.OpenableColumns
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.view.RoundedCorner
import android.view.WindowManager
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.android.RenderMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

// audio_service 要求宿主 Activity 挂进它的媒体会话生命周期，
// 否则通知栏/锁屏控件不会工作（D7：平台侧播放）。
class MainActivity : AudioServiceActivity() {
    private companion object {
        const val CHANNEL = "cc.baka.music/documents"
        const val REQUEST_SAVE_BACKUP = 4101
        const val REQUEST_PICK_BACKUP = 4102
        const val REQUEST_PICK_DIRECTORY = 4103
        const val REQUEST_PICK_PLUGINS = 4104
    }

    private var pendingResult: MethodChannel.Result? = null
    private var statusBarBehavior: Int? = null
    private var pendingPayload: ByteArray? = null
    private var pendingSourceFile: File? = null
    private var pendingExportName: String? = null

    // SurfaceView is the ordinary high-performance path. The old container
    // workaround is opt-in at build time; choose before FlutterView creation,
    // without recreating the shared audio engine on background/foreground.
    override fun getRenderMode(): RenderMode =
        if (BuildConfig.BAKA_TEXTURE_RENDERING) RenderMode.texture else super.getRenderMode()

    // Flutter invokes this only after its route stack has handled Back.
    // Keep the task/engine alive on older Android and Android containers too.
    override fun popSystemNavigator(): Boolean = moveTaskToBack(false)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cc.baka.music/screen")
            .setMethodCallHandler { call, result ->
                if (call.method == "setStatusBarHidden") {
                    val hidden = call.arguments as? Boolean
                    if (hidden == null) {
                        result.error("invalid_argument", "Expected a boolean", null)
                    } else {
                        val controller = WindowCompat.getInsetsController(window, window.decorView)
                        if (hidden) {
                            if (statusBarBehavior == null) statusBarBehavior = controller.systemBarsBehavior
                            controller.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                            controller.hide(WindowInsetsCompat.Type.statusBars())
                        } else {
                            controller.show(WindowInsetsCompat.Type.statusBars())
                            statusBarBehavior?.let { controller.systemBarsBehavior = it }
                            statusBarBehavior = null
                        }
                        result.success(null)
                    }
                } else if (call.method == "setKeepScreenOn") {
                    val enabled = call.arguments as? Boolean
                    if (enabled == null) {
                        result.error("invalid_argument", "Expected a boolean", null)
                    } else {
                        if (enabled) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                        result.success(null)
                    }
                } else if (call.method != "roundedCorners") {
                    result.notImplemented()
                } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    val insets = window.decorView.rootWindowInsets
                    val density = resources.displayMetrics.density.toDouble()
                    result.success(if (insets == null) null else listOf(
                        RoundedCorner.POSITION_TOP_LEFT,
                        RoundedCorner.POSITION_TOP_RIGHT,
                        RoundedCorner.POSITION_BOTTOM_RIGHT,
                        RoundedCorner.POSITION_BOTTOM_LEFT,
                    ).map { position ->
                        (insets.getRoundedCorner(position)?.radius ?: 0) / density
                    })
                } else {
                    result.success(null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cc.baka.music/background")
            .setMethodCallHandler { call, result ->
                if (call.method == "finishForSleep") {
                    result.success(null)
                    finishAndRemoveTask()
                    return@setMethodCallHandler
                }
                if (call.method == "openNotificationSettings") {
                    val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                            .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                    } else {
                        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                            Uri.parse("package:$packageName"))
                    }
                    try {
                        startActivity(intent)
                        result.success(true)
                    } catch (_: android.content.ActivityNotFoundException) {
                        result.success(false)
                    } catch (_: SecurityException) {
                        result.success(false)
                    }
                    return@setMethodCallHandler
                }
                if (call.method != "openBatterySettings") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val powerManager = getSystemService(POWER_SERVICE) as PowerManager
                val intents = mutableListOf<Intent>()
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M &&
                    !powerManager.isIgnoringBatteryOptimizations(packageName)) {
                    intents.add(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                        Uri.parse("package:$packageName")))
                    intents.add(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                }
                intents.add(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.parse("package:$packageName")))
                var opened = false
                for (intent in intents) {
                    try {
                        startActivity(intent)
                        opened = true
                        break
                    } catch (_: android.content.ActivityNotFoundException) {
                        // Some Android containers omit the battery settings activity.
                    } catch (_: SecurityException) {
                        // Fall back to an ordinary settings page when restricted.
                    }
                }
                result.success(opened)
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler(::handleDocumentCall)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cc.baka.music/share")
            .setMethodCallHandler { call, result ->
                if (call.method != "shareText") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val message = call.argument<String>("message").orEmpty()
                if (message.isEmpty()) {
                    result.error("empty", "分享内容为空", null)
                    return@setMethodCallHandler
                }
                val send = Intent(Intent.ACTION_SEND).apply {
                    type = "text/plain"
                    putExtra(Intent.EXTRA_TEXT, message)
                    putExtra(Intent.EXTRA_SUBJECT, call.argument<String>("title").orEmpty())
                }
                try {
                    startActivity(Intent.createChooser(send, call.argument<String>("chooserTitle")))
                    // Launch success is not delivery confirmation. Dismissing
                    // the chooser must not trigger a clipboard fallback.
                    result.success(true)
                } catch (_: android.content.ActivityNotFoundException) {
                    result.success(false)
                } catch (_: SecurityException) {
                    result.success(false)
                }
            }
    }

    private fun handleDocumentCall(call: MethodCall, result: MethodChannel.Result) {
        if (pendingResult != null) {
            result.error("busy", "另一个文件选择器仍在显示", null)
            return
        }
        when (call.method) {
            "downloadStorageInfo" -> result.success(mapOf(
                "music" to android.os.Environment.getExternalStoragePublicDirectory(
                    android.os.Environment.DIRECTORY_MUSIC
                ).absolutePath,
                "sdk" to android.os.Build.VERSION.SDK_INT,
            ))
            "verifyLocalMusicDirectory" -> {
                val access = if (Build.VERSION.SDK_INT >= 30) Environment.isExternalStorageManager()
                    else checkSelfPermission(android.Manifest.permission.READ_EXTERNAL_STORAGE) ==
                        android.content.pm.PackageManager.PERMISSION_GRANTED
                if (!access) {
                    result.success(mapOf("availability" to "permissionRequired"))
                    return
                }
                val path = call.argument<String>("directory")
                try {
                    require(path != null && File(path).isAbsolute)
                    val root = File(path).canonicalFile
                    result.success(if (root.isDirectory && root.canRead())
                        mapOf("availability" to "available", "directory" to root.path)
                        else mapOf("availability" to "offline"))
                } catch (_: Exception) {
                    result.success(mapOf("availability" to "offline"))
                }
            }
            "pickDownloadDirectory", "pickLocalMusicDirectory" -> {
                pendingResult = result
                try {
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        if (call.method == "pickDownloadDirectory") {
                            addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                        }
                        putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                    }
                    startActivityForResult(intent, REQUEST_PICK_DIRECTORY)
                } catch (error: Exception) {
                    pendingResult = null
                    result.error("directory_picker", error.message, null)
                }
            }
            "saveBackup", "saveBytes", "saveFile" -> {
                val fileName =
                    call.argument<String>("fileName") ?: "BakaMusicBackup.json"
                pendingSourceFile = null
                if (call.method == "saveFile") {
                    val source = call.argument<String>("path")?.let { File(it) }
                    if (source == null || !source.isAbsolute || !source.isFile || !source.canRead()) {
                        result.error("document_io", "Invalid export file", null)
                        return
                    }
                    pendingSourceFile = source
                }
                pendingPayload = if (call.method == "saveFile") {
                    null
                } else if (call.method == "saveBytes") {
                    call.argument<ByteArray>("bytes") ?: run {
                        result.error("document_io", "Missing binary data", null)
                        return
                    }
                } else {
                    (call.argument<String>("payload") ?: "").toByteArray(Charsets.UTF_8)
                }
                pendingResult = result
                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = call.argument<String>("mimeType") ?: "application/json"
                    putExtra(Intent.EXTRA_TITLE, fileName)
                }
                pendingExportName = fileName
                try {
                    startActivityForResult(intent, REQUEST_SAVE_BACKUP)
                } catch (error: Exception) {
                    pendingPayload = null
                    pendingSourceFile = null
                    pendingExportName = null
                    pendingResult = null
                    result.error("document_io", error.message, null)
                }
            }

            "pickBackup", "pickPlugin" -> {
                pendingResult = result
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                    type = if (call.method == "pickPlugin") "*/*" else "application/json"
                    putExtra(Intent.EXTRA_ALLOW_MULTIPLE, call.method == "pickPlugin")
                    putExtra(
                        Intent.EXTRA_MIME_TYPES,
                        if (call.method == "pickPlugin") arrayOf("application/javascript", "text/javascript", "text/plain", "application/octet-stream") else arrayOf("application/json", "text/json", "text/plain"),
                    )
                }
                try {
                    startActivityForResult(intent, if (call.method == "pickPlugin") REQUEST_PICK_PLUGINS else REQUEST_PICK_BACKUP)
                } catch (error: Exception) {
                    pendingResult = null
                    result.error("document_io", error.message, null)
                }
            }

            else -> result.notImplemented()
        }
    }

    @Deprecated("Deprecated in Android SDK; retained for FlutterActivity compatibility")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_SAVE_BACKUP && requestCode != REQUEST_PICK_BACKUP &&
            requestCode != REQUEST_PICK_DIRECTORY && requestCode != REQUEST_PICK_PLUGINS) {
            return
        }

        val result = pendingResult ?: return
        pendingResult = null
        val uri = data?.data
        if (requestCode == REQUEST_PICK_PLUGINS) {
            if (resultCode != Activity.RESULT_OK) {
                result.success(null)
                return
            }
            val uris = linkedSetOf<Uri>()
            data?.clipData?.let { clip ->
                for (index in 0 until clip.itemCount) uris.add(clip.getItemAt(index).uri)
            }
            if (uri != null) uris.add(uri)
            // One unreadable/oversized file must not discard the other selections.
            val files = uris.map { selected ->
                var name = selected.lastPathSegment ?: "plugin.js"
                try {
                    name = displayName(selected)
                    val bytes = contentResolver.openInputStream(selected)!!.use {
                        it.readBytesWithLimit(5 * 1024 * 1024)
                    }
                    mapOf("name" to name, "payload" to bytes.toString(Charsets.UTF_8))
                } catch (error: Exception) {
                    mapOf("name" to name, "error" to (error.message ?: "File read failed"))
                }
            }
            result.success(files)
            return
        }
        if (resultCode != Activity.RESULT_OK || uri == null) {
            pendingPayload = null
            pendingSourceFile = null
            pendingExportName = null
            result.success(null)
            return
        }

        try {
            if (requestCode == REQUEST_PICK_DIRECTORY) {
                // Downloads, Rust validation and tag writing use real file paths.
                // A content URI is not a filesystem path; accept local volumes only.
                result.success(localDirectoryPath(uri))
            } else if (requestCode == REQUEST_SAVE_BACKUP) {
                val source = pendingSourceFile
                val payload = pendingPayload ?: byteArrayOf()
                val fileName = pendingExportName ?: "export"
                pendingPayload = null
                pendingSourceFile = null
                pendingExportName = null
                // Video exports stream on a worker rather than copying hundreds
                // of MB through a platform message or blocking the main thread.
                Thread {
                    try {
                        contentResolver.openOutputStream(uri, "wt")!!.use { output ->
                            if (source != null) source.inputStream().use { it.copyTo(output) }
                            else output.write(payload)
                        }
                        val location = exportDisplayLocation(uri, fileName)
                        runOnUiThread { result.success(location) }
                    } catch (error: Exception) {
                        runOnUiThread { result.error("document_io", error.message, null) }
                    }
                }.start()
            } else {
                val grantFlags = data.flags and
                    (Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                if (grantFlags != 0) {
                    try {
                        contentResolver.takePersistableUriPermission(uri, grantFlags)
                    } catch (_: SecurityException) {
                        // A one-shot grant is still valid for this import.
                    }
                }
                val payload = contentResolver.openInputStream(uri)!!
                    .bufferedReader(Charsets.UTF_8).use { it.readText() }
                result.success(mapOf("name" to displayName(uri), "payload" to payload))
            }
        } catch (error: Exception) {
            pendingPayload = null
            result.error("document_io", error.message, null)
        }
    }

    private fun java.io.InputStream.readBytesWithLimit(limit: Int): ByteArray {
        val output = java.io.ByteArrayOutputStream()
        val buffer = ByteArray(8192)
        while (true) {
            val count = read(buffer, 0, minOf(buffer.size, limit + 1 - output.size()))
            if (count == -1) break
            output.write(buffer, 0, count)
            require(output.size() <= limit) { "插件超过 5 MB" }
        }
        return output.toByteArray()
    }

    private fun localDirectoryPath(uri: Uri): String {
        require(uri.authority == "com.android.externalstorage.documents") {
            "请选择内部存储或 SD 卡上的本地文件夹"
        }
        val parts = DocumentsContract.getTreeDocumentId(uri).split(":", limit = 2)
        require(parts.size == 2) { "目录标识无效，请重新选择" }
        val root = localVolumeRoot(parts[0])
        requireNotNull(root) { "所选存储卷尚未挂载" }
        val base = root.canonicalFile
        val selected = File(base, parts[1]).canonicalFile
        require(selected == base || selected.path.startsWith(base.path + File.separator)) {
            "目录路径超出所选存储卷"
        }
        require(selected.isDirectory) { "所选文件夹已不存在" }
        return selected.absolutePath
    }

    private fun localVolumeRoot(volume: String): File? =
        if (volume.equals("primary", ignoreCase = true)) {
            Environment.getExternalStorageDirectory()
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val manager = getSystemService(STORAGE_SERVICE) as StorageManager
            manager.storageVolumes.firstOrNull {
                it.uuid.equals(volume, ignoreCase = true)
            }?.directory
        } else {
            getExternalFilesDirs(null).filterNotNull().mapNotNull { dir ->
                val path = dir.absolutePath.substringBefore("/Android/data/")
                File(path).takeIf { it.name.equals(volume, ignoreCase = true) }
            }.firstOrNull()
        }

    // Save results are presentation labels, not URIs for future file access.
    private fun exportDisplayLocation(uri: Uri, fallbackName: String): String {
        try {
            if (uri.authority == "com.android.externalstorage.documents") {
                // getDocumentId already decodes percent escapes, including Unicode.
                val parts = DocumentsContract.getDocumentId(uri).split(":", limit = 2)
                if (parts.size == 2) {
                    val root = localVolumeRoot(parts[0])
                    val base = root?.canonicalFile
                    if (base != null) {
                        val file = File(base, parts[1]).canonicalFile
                        if (file.path.startsWith(base.path + File.separator)) return file.path
                    }
                }
            }
        } catch (_: Exception) {
            // A label lookup must not turn a successful write into a failure.
        }
        return try { displayName(uri, fallbackName) } catch (_: Exception) { fallbackName }
    }

    private fun displayName(uri: Uri, fallbackName: String = "backup.json"): String {
        var cursor: Cursor? = null
        return try {
            cursor = contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME),
                null,
                null,
                null,
            )
            if (cursor != null && cursor.moveToFirst())
                cursor.getString(0)?.takeIf { it.isNotBlank() } ?: fallbackName
            else fallbackName
        } finally {
            cursor?.close()
        }
    }
}
