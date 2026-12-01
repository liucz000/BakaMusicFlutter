package cc.baka.music

import android.app.Application
import com.ryanheise.audioservice.AudioServicePlugin

/** The playback service may create the main engine before any Activity exists. */
class BakaApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        // Keep audio_service's lazy creation, cache and route selection. The
        // hook also runs if it destroys and recreates an engine in this process.
        AudioServicePlugin.setFlutterEngineInitializer { engine ->
            engine.plugins.add(DownloadStoragePlugin())
            engine.plugins.add(AppIconPlugin())
            engine.plugins.add(DesktopLyricsPlugin())
            engine.plugins.add(OriginalMusicPlugin())
            engine.plugins.add(DocumentTreePlugin())
            engine.plugins.add(MediaStoreMusicPlugin())
            engine.plugins.add(PlayerControlsAccessibilityPlugin())
        }
    }
}
