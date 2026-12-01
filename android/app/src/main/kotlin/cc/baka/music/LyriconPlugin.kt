package cc.baka.music

import android.content.Context
import android.media.session.PlaybackState
import android.os.SystemClock
import cc.baka.music.LyriconPayload.objectMap
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.github.proify.lyricon.lyric.model.Song
import io.github.proify.lyricon.provider.LyriconFactory
import io.github.proify.lyricon.provider.LyriconProvider
import io.github.proify.lyricon.provider.ProviderMetadata

/** Owned by the shared audio engine; Activity pauses/detaches do not stop lyrics. */
class LyriconPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private var context: Context? = null
    private var channel: MethodChannel? = null
    private var provider: LyriconProvider? = null
    private var lastSong: Song? = null
    private var hasSong = false

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "cc.baka.music/lyricon").also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "initialize" -> {
                    if (provider == null) {
                        provider = LyriconFactory.createProvider(
                            context = requireNotNull(context),
                            metadata = ProviderMetadata.of("identifier" to "baka", "platform" to "baka"),
                        ).also { it.autoSync = true; it.register() }
                    }
                }
                "setSong" -> {
                    val song = LyriconPayload.song(call.arguments)
                    if (!hasSong || song != lastSong) {
                        provider?.player?.setSong(song)
                        lastSong = song
                        hasSong = true
                    }
                }
                "setState" -> {
                    val state = LyriconPayload.state(call.arguments)
                    // The SDK central clamps its clock to zero; retain signed
                    // Rust/Dart offset positions until this final SDK boundary.
                    val position = state.position.coerceAtLeast(0L)
                    val player = provider?.player
                    player?.setPlaybackState(PlaybackState.Builder().setState(
                        if (state.playing) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED,
                        position, state.speed, SystemClock.elapsedRealtime(),
                    ).build())
                    if (state.discontinuity) player?.seekTo(position)
                }
                "setDisplay" -> {
                    val map = call.arguments.objectMap()
                    val translation = map["translation"] as? Boolean ?: error("Invalid translation")
                    val roma = map["roma"] as? Boolean ?: error("Invalid roma")
                    provider?.player?.setDisplayTranslation(translation)
                    provider?.player?.setDisplayRoma(roma)
                }
                "dispose" -> dispose()
                else -> { result.notImplemented(); return }
            }
            result.success(null)
        } catch (error: Exception) {
            // A rejected new song must never leave the previous song's words up.
            if (call.method == "setSong") {
                runCatching { provider?.player?.setSong(null) }
                lastSong = null
                hasSong = false
            }
            result.error("lyricon", error.message ?: "Lyricon unavailable", null)
        }
    }

    private fun dispose() {
        val previous = provider
        provider = null
        lastSong = null
        hasSong = false
        try { previous?.player?.setSong(null) } finally { previous?.destroy() }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        runCatching { dispose() }
        context = null
    }
}
