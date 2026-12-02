package cc.baka.music

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.media.audiofx.AudioEffect
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Launch the device's audio-effects UI for the active playback session. */
internal object SystemAudioEffects {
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
        val intent = Intent(AudioEffect.ACTION_DISPLAY_AUDIO_EFFECT_CONTROL_PANEL).apply {
            putExtra(AudioEffect.EXTRA_AUDIO_SESSION, session)
            putExtra(AudioEffect.EXTRA_PACKAGE_NAME, activity.packageName)
            putExtra(AudioEffect.EXTRA_CONTENT_TYPE, AudioEffect.CONTENT_TYPE_MUSIC)
        }
        try {
            activity.startActivity(intent)
            result.success(true)
        } catch (_: ActivityNotFoundException) {
            result.success(false)
        } catch (_: SecurityException) {
            result.success(false)
        }
    }
}
