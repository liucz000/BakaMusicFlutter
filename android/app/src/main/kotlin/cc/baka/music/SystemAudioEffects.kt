package cc.baka.music

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.media.audiofx.AudioEffect
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Launch the device's audio-effects UI for the active playback session. */
internal object SystemAudioEffects {
    private const val REQUEST_CODE = 666

    fun handle(activity: Activity, call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "openSystemEqualizer") {
            result.notImplemented()
            return
        }
        val session = call.argument<Number>("audioSessionId")?.toInt()
        if (session == null || session <= 0) {
            result.success(false)
            return
        }
        try {
            // Some OEM effect panels only advertise a handler after the active
            // session has been registered. This is the same handshake used by
            // the reference player when its audio output becomes active.
            activity.sendBroadcast(openControlSessionIntent(activity.packageName, session))
            activity.startActivityForResult(displayControlPanelIntent(session), REQUEST_CODE)
            result.success(true)
        } catch (_: ActivityNotFoundException) {
            result.success(false)
        } catch (_: SecurityException) {
            result.success(false)
        } catch (_: RuntimeException) {
            result.success(false)
        }
    }

    internal fun openControlSessionIntent(packageName: String, session: Int): Intent =
        Intent(AudioEffect.ACTION_OPEN_AUDIO_EFFECT_CONTROL_SESSION).apply {
            putExtra(AudioEffect.EXTRA_AUDIO_SESSION, session)
            putExtra(AudioEffect.EXTRA_PACKAGE_NAME, packageName)
            putExtra(AudioEffect.EXTRA_CONTENT_TYPE, AudioEffect.CONTENT_TYPE_MUSIC)
        }

    internal fun displayControlPanelIntent(session: Int): Intent =
        Intent(AudioEffect.ACTION_DISPLAY_AUDIO_EFFECT_CONTROL_PANEL).apply {
            putExtra(AudioEffect.EXTRA_AUDIO_SESSION, session)
        }
}
