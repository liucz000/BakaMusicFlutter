package cc.baka.music

import android.media.audiofx.AudioEffect
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [35])
class SystemAudioEffectsTest {
    @Test
    fun displayPanelIntentUsesOnlyTheActiveSession() {
        val intent = SystemAudioEffects.displayControlPanelIntent(42)

        assertEquals(AudioEffect.ACTION_DISPLAY_AUDIO_EFFECT_CONTROL_PANEL, intent.action)
        assertEquals(42, intent.getIntExtra(AudioEffect.EXTRA_AUDIO_SESSION, -1))
        assertNull(intent.getStringExtra(AudioEffect.EXTRA_PACKAGE_NAME))
        assertEquals(-1, intent.getIntExtra(AudioEffect.EXTRA_CONTENT_TYPE, -1))
    }

    @Test
    fun openControlSessionIntentRegistersPackageAndMusicContent() {
        val intent = SystemAudioEffects.openControlSessionIntent("cc.baka.music", 42)

        assertEquals(AudioEffect.ACTION_OPEN_AUDIO_EFFECT_CONTROL_SESSION, intent.action)
        assertEquals(42, intent.getIntExtra(AudioEffect.EXTRA_AUDIO_SESSION, -1))
        assertEquals("cc.baka.music", intent.getStringExtra(AudioEffect.EXTRA_PACKAGE_NAME))
        assertEquals(
            AudioEffect.CONTENT_TYPE_MUSIC,
            intent.getIntExtra(AudioEffect.EXTRA_CONTENT_TYPE, -1),
        )
    }
}
