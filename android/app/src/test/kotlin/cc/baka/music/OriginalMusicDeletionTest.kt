package cc.baka.music

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowContentResolver
import java.util.concurrent.TimeUnit

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28], manifest = Config.NONE)
class OriginalMusicDeletionTest {
    private lateinit var plugin: OriginalMusicPlugin
    private lateinit var provider: MediaProvider
    private val uri = "content://media/external/audio/media/42"

    class MediaProvider : ContentProvider() {
        var exists = true
        var actuallyRemove = true
        var nullQuery = false
        var permissionDenied = false
        var deletes = 0
        override fun onCreate() = true
        override fun getType(uri: Uri) = "audio/mpeg"
        override fun query(uri: Uri, projection: Array<out String>?, selection: String?,
            selectionArgs: Array<out String>?, sortOrder: String?): Cursor? {
            if (nullQuery) return null
            return MatrixCursor(arrayOf("_id")).apply { if (exists) addRow(arrayOf(42)) }
        }
        override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int {
            if (permissionDenied) throw SecurityException()
            deletes++
            if (actuallyRemove) exists = false
            return 1
        }
        override fun insert(uri: Uri, values: ContentValues?): Uri? = null
        override fun update(uri: Uri, values: ContentValues?, selection: String?,
            selectionArgs: Array<out String>?): Int = 0
    }

    private class Result : MethodChannel.Result {
        var value: Any? = null
        var error: String? = null
        var completed = false
        override fun success(result: Any?) { value = result; completed = true }
        override fun error(code: String, message: String?, details: Any?) {
            error = code; completed = true
        }
        override fun notImplemented() { fail("unexpected method") }
    }

    @Before fun setup() {
        plugin = OriginalMusicPlugin()
        OriginalMusicPlugin::class.java.getDeclaredField("context").apply {
            isAccessible = true
            set(plugin, RuntimeEnvironment.getApplication())
        }
        provider = MediaProvider()
        ShadowContentResolver.registerProviderInternal("media", provider)
    }

    @After fun cleanup() {
        executor().shutdownNow()
    }

    private fun executor() = OriginalMusicPlugin::class.java.getDeclaredField("io").let {
        it.isAccessible = true
        it.get(plugin) as java.util.concurrent.ExecutorService
    }

    private fun delete(): Result {
        val result = Result()
        plugin.onMethodCall(MethodCall("delete", mapOf("uri" to uri)), result)
        drain()
        assertTrue(result.completed)
        return result
    }

    private fun drain() {
        executor().submit {}.get(5, TimeUnit.SECONDS)
        shadowOf(Looper.getMainLooper()).idle()
    }

    @Test fun confirmsActualRemoval() {
        assertEquals(true, delete().value)
        assertFalse(provider.exists)
        assertEquals(1, provider.deletes)
    }

    @Test fun refusesProviderSuccessWhenOriginalRemains() {
        provider.actuallyRemove = false
        assertEquals("original_music_delete_refused", delete().error)
        assertTrue(provider.exists)
    }

    @Test fun nullQueryIsNotEvidenceOfRemoval() {
        provider.nullQuery = true
        assertEquals("original_music_delete_refused", delete().error)
    }

    @Test fun distinguishesPermissionRefusal() {
        provider.permissionDenied = true
        assertEquals("original_music_permission_required", delete().error)
        assertTrue(provider.exists)
    }

    @Test fun doesNotClaimUnownedActivityResults() {
        assertFalse(plugin.onActivityResult(4208, -1, null))
        assertFalse(plugin.onActivityResult(4211, -1, null))
        assertFalse(plugin.onActivityResult(4207, -1, null))
    }

    private fun pendingConsent(retry: Boolean = false, requestCode: Int = 4211): Result {
        val result = Result()
        val type = OriginalMusicPlugin::class.java.declaredClasses.single { it.simpleName == "Deletion" }
        val job = type.declaredConstructors.single().apply { isAccessible = true }
            .newInstance(Uri.parse(uri), result)
        type.getDeclaredField("awaitingConsent").apply { isAccessible = true; set(job, true) }
        type.getDeclaredField("retryAfterConsent").apply { isAccessible = true; set(job, retry) }
        type.getDeclaredField("requestCode").apply { isAccessible = true; set(job, requestCode) }
        OriginalMusicPlugin::class.java.getDeclaredField("deletion").apply {
            isAccessible = true; set(plugin, job)
        }
        return result
    }

    @Test fun cancellationCompletesOnlyOwnedRequestOnce() {
        val result = pendingConsent()
        assertFalse(plugin.onActivityResult(4208, 0, null))
        assertFalse(result.completed)
        assertTrue(plugin.onActivityResult(4211, 0, null))
        assertEquals(false, result.value)
        assertFalse(plugin.onActivityResult(4211, 0, null))
        assertEquals(0, provider.deletes)
    }

    @Test fun permanentDetachFailsPendingConsent() {
        val result = pendingConsent()
        plugin.onDetachedFromActivity()
        assertEquals("original_music_unavailable", result.error)
        assertFalse(plugin.onActivityResult(4211, -1, null))
    }

    @Test fun staleDetachedResultCannotCompleteSuccessorConsent() {
        pendingConsent()
        plugin.onDetachedFromActivity()
        val successor = pendingConsent(requestCode = 4212)
        assertFalse(plugin.onActivityResult(4211, -1, null))
        assertFalse(successor.completed)
        assertTrue(plugin.onActivityResult(4212, 0, null))
        assertEquals(false, successor.value)
    }

    @Test fun configurationDetachRetainsConsentOwnership() {
        val result = pendingConsent()
        plugin.onDetachedFromActivityForConfigChanges()
        assertFalse(result.completed)
        assertTrue(plugin.onActivityResult(4211, 0, null))
        assertEquals(false, result.value)
    }

    @Test @Config(sdk = [29]) fun approvedAndroid10ConsentRetriesExactDeletion() {
        val result = pendingConsent(retry = true)
        assertTrue(plugin.onActivityResult(4211, -1, null))
        drain()
        assertEquals(true, result.value)
        assertEquals(1, provider.deletes)
        assertFalse(provider.exists)
    }

    @Test @Config(sdk = [30]) fun approvedAndroid11ConsentOnlyVerifiesSystemDeletion() {
        val result = pendingConsent()
        provider.exists = false
        assertTrue(plugin.onActivityResult(4211, -1, null))
        drain()
        assertEquals(true, result.value)
        assertEquals(0, provider.deletes)
    }

    @Test @Config(sdk = [30]) fun approvedConsentStillFailsIfOriginalRemains() {
        val result = pendingConsent()
        assertTrue(plugin.onActivityResult(4211, -1, null))
        drain()
        assertEquals("original_music_delete_refused", result.error)
        assertEquals(0, provider.deletes)
    }
}
