package com.ryanheise.just_audio;

import android.content.ContextWrapper;
import androidx.media3.common.C;
import androidx.media3.common.Timeline;
import androidx.media3.exoplayer.analytics.AnalyticsListener.EventTime;
import androidx.media3.exoplayer.audio.AudioSink.AudioTrackConfig;
import java.util.Map;
import org.junit.Test;
import static org.junit.Assert.*;

public class BakaAudioDiagnosticsTest {
    private final BakaAudioDiagnostics diagnostics = new BakaAudioDiagnostics();
    private final EventTime time = new EventTime(Long.MAX_VALUE, Timeline.EMPTY,
        0, null, 0, Timeline.EMPTY, 0, null, 0, 0);

    private Map<String, Object> snapshot() {
        return diagnostics.snapshot(new ContextWrapper(null), null);
    }

    @Test public void sourceResetPreservesLiveTrackAndDecoderUntilRelease() {
        AudioTrackConfig track = new AudioTrackConfig(C.ENCODING_PCM_16BIT,
            48000, 12, false, false, 4096);
        diagnostics.onAudioDecoderInitialized(time, "fixture-decoder", 0, 0);
        diagnostics.onAudioTrackInitialized(time, track);
        diagnostics.onAudioPositionAdvancing(time, 0);

        diagnostics.reset();

        Map<String, Object> result = snapshot();
        assertEquals(true, result.get("trackInitialized"));
        assertEquals("fixture-decoder", result.get("decoder"));
        assertEquals(2, result.get("sinkChannels"));
        assertEquals(48000, result.get("sinkSampleRate"));
        assertEquals(C.ENCODING_PCM_16BIT, result.get("sinkEncoding"));
        assertEquals(false, result.get("positionAdvancingObserved"));
        assertEquals(false, result.get("spatialOutputVerified"));

        diagnostics.onAudioTrackReleased(time, track);
        diagnostics.onAudioDecoderReleased(time, "fixture-decoder");
        assertEquals(false, snapshot().get("trackInitialized"));
        assertNull(snapshot().get("decoder"));
        assertFalse(snapshot().containsKey("sinkSampleRate"));
    }

    @Test public void delayedOldTrackReleaseDoesNotClearNewConfiguration() {
        AudioTrackConfig oldTrack = new AudioTrackConfig(C.ENCODING_PCM_16BIT,
            44100, 12, false, false, 4096);
        AudioTrackConfig newTrack = new AudioTrackConfig(C.ENCODING_PCM_FLOAT,
            48000, 12, false, false, 4096);
        diagnostics.onAudioTrackInitialized(time, oldTrack);
        diagnostics.reset();
        diagnostics.onAudioTrackInitialized(time, newTrack);
        diagnostics.onAudioTrackReleased(time, oldTrack);
        assertEquals(true, snapshot().get("trackInitialized"));
        assertEquals(48000, snapshot().get("sinkSampleRate"));
        assertEquals(C.ENCODING_PCM_FLOAT, snapshot().get("sinkEncoding"));
    }
}
