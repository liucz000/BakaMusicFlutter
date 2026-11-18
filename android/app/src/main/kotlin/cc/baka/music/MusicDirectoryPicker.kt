package cc.baka.music

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.DocumentsContract

/** A directory picker has no MIME filter or CATEGORY_OPENABLE (files only). */
object MusicDirectoryPicker {
    fun intent(write: Boolean = false): Intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or
            Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or Intent.FLAG_GRANT_PREFIX_URI_PERMISSION)
        if (write) addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
        // Start in Music, rather than an OEM picker's stale/unsupported location.
        if (Build.VERSION.SDK_INT >= 26) {
            putExtra(DocumentsContract.EXTRA_INITIAL_URI,
                Uri.parse("content://com.android.externalstorage.documents/document/primary%3AMusic"))
        }
        putExtra("android.content.extra.SHOW_ADVANCED", true)
    }
}
