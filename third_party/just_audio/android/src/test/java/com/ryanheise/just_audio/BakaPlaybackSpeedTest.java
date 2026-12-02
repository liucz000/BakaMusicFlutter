package com.ryanheise.just_audio;

import android.content.Context;
import android.media.AudioTrack;
import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.common.MimeTypes;
import androidx.media3.common.PlaybackParameters;
import androidx.media3.exoplayer.audio.AudioSink;
import androidx.media3.exoplayer.audio.DefaultAudioSink;
import java.lang.reflect.Proxy;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;
import static org.junit.Assert.*;

@RunWith(RobolectricTestRunner.class)
@Config(manifest = Config.NONE, sdk = 35)
public class BakaPlaybackSpeedTest {
    @Test public void floatOutputAppliesLiveSpeedChangesToAudioTrack() throws Exception {
        checkOutput(C.ENCODING_PCM_FLOAT, 1f);
    }

    @Test public void highResolutionOutputAppliesSpeedSelectedBeforePlayback() throws Exception {
        checkOutput(C.ENCODING_PCM_24BIT, .5f);
    }

    @Test public void integerOutputAlsoAppliesLiveSpeedChanges() throws Exception {
        checkOutput(C.ENCODING_PCM_16BIT, 1f);
    }

    @SuppressWarnings("deprecation")
    private void checkOutput(int encoding, float initialSpeed) throws Exception {
        Context context = RuntimeEnvironment.getApplication();
        AudioTrack[] track = {null};
        DefaultAudioSink sink = AudioPlayer.pcmAudioSinkBuilder(context)
            .setAudioTrackProvider((config, attributes, sessionId, outputContext) -> {
                assertEquals(encoding == C.ENCODING_PCM_16BIT
                    ? C.ENCODING_PCM_16BIT : C.ENCODING_PCM_FLOAT, config.encoding);
                track[0] = DefaultAudioSink.AudioTrackProvider.DEFAULT
                    .getAudioTrack(config, attributes, sessionId, outputContext);
                return track[0];
            }).build();
        try {
            sink.setListener((AudioSink.Listener) Proxy.newProxyInstance(getClass().getClassLoader(),
                new Class<?>[]{AudioSink.Listener.class}, (proxy, method, args) -> null));
            sink.configure(new AudioSink.AudioSinkConfig.Builder(new Format.Builder()
                .setSampleMimeType(MimeTypes.AUDIO_RAW).setSampleRate(48000)
                .setChannelCount(2).setPcmEncoding(encoding).build()).build());
            sink.setPlaybackParameters(new PlaybackParameters(initialSpeed));
            ByteBuffer pcm = ByteBuffer.allocateDirect(480 * 2 * (encoding == C.ENCODING_PCM_FLOAT
                ? 4 : encoding == C.ENCODING_PCM_24BIT ? 3 : 2)).order(ByteOrder.nativeOrder());
            sink.play();
            assertTrue(sink.handleBuffer(pcm, 0, 1));
            assertNotNull(track[0]);
            assertNotNull("Playback parameters must reach AudioTrack", track[0].getPlaybackParams());
            assertEquals(initialSpeed, track[0].getPlaybackParams().getSpeed(), .001f);
            for (float speed : new float[]{.5f, .75f, 1.25f, 1.5f, 2f, 3f, 1f}) {
                sink.setPlaybackParameters(new PlaybackParameters(speed));
                // Check the output itself: the player clock alone accepted these
                // requests even when float PCM silently bypassed software speed.
                assertEquals(speed, track[0].getPlaybackParams().getSpeed(), .001f);
                assertEquals(1f, track[0].getPlaybackParams().getPitch(), .001f);
                assertEquals(speed, sink.getPlaybackParameters().speed, .001f);
            }
        } finally {
            sink.release();
        }
    }
}
