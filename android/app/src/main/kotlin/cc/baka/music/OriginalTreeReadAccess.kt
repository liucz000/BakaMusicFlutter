package cc.baka.music

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Process
import android.provider.DocumentsContract

/** Honour the system URI grant even when a provider accepts an ungranted read. */
object OriginalTreeReadAccess {
    @JvmStatic
    fun requireRead(context: Context, uri: Uri) {
        // Single-document VIEW access keeps its existing provider/temporary-grant
        // contract. Tree sources always originate from the explicit tree picker.
        if (!DocumentsContract.isTreeUri(uri)) return
        if (context.checkUriPermission(uri, Process.myPid(), Process.myUid(),
                Intent.FLAG_GRANT_READ_URI_PERMISSION) != PackageManager.PERMISSION_GRANTED) {
            throw SecurityException("original_music_permission_required")
        }
    }
}
