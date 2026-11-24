package com.ryanheise.just_audio;

import android.os.Handler;
import android.os.Looper;
import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.exoplayer.audio.AudioSink;
import java.lang.reflect.Proxy;
import java.nio.ByteBuffer;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;
import static org.junit.Assert.*;

@RunWith(RobolectricTestRunner.class)
@Config(manifest = Config.NONE, sdk = 35)
public class BakaAc4AudioRendererTest {
    @Test public void probesRenderedTwelveSpeakersInsteadOfTwentyOneObjectSignals() throws Exception {
        boolean[] checked = {false};
        AudioSink sink = (AudioSink)Proxy.newProxyInstance(getClass().getClassLoader(),
            new Class<?>[]{AudioSink.class}, (p, m, args) -> {
                if (m.getName().equals("supportsFormat")) {
                    Format pcm = (Format)args[0];
                    assertEquals(12, pcm.channelCount);
                    assertEquals(0x2d63f << 2, pcm.channelMask);
                    checked[0] = true;
                    return true;
                }
                return null;
            });
        BakaAc4Policy policy = new BakaAc4Policy();
        assertTrue(policy.retry("audio/ac4", false, 4001));
        BakaAc4AudioRenderer renderer = new BakaAc4AudioRenderer(RuntimeEnvironment.getApplication(),
            new Handler(Looper.getMainLooper()), null, sink, policy);
        assertEquals(C.FORMAT_HANDLED, renderer.supportsFormatInternal(new Format.Builder()
            .setSampleMimeType("audio/ac4").setSampleRate(48000).setChannelCount(21).build()));
        assertTrue(checked[0]);
    }

    @Test public void forwardsDecoded714SpeakerMaskToSinkFormat() throws Exception {
        AudioSink sink = (AudioSink)Proxy.newProxyInstance(getClass().getClassLoader(),
            new Class<?>[]{AudioSink.class}, (p, m, args) -> null);
        BakaAc4AudioRenderer renderer = new BakaAc4AudioRenderer(RuntimeEnvironment.getApplication(),
            new Handler(Looper.getMainLooper()), null, sink, new BakaAc4Policy());
        BakaAc4Decoder decoder = new BakaAc4Decoder(new Format.Builder().setChannelCount(2).build(),
            new BakaAc4Decoder.Bridge() {
                public long create() { return 1; }
                public long decode(long h, ByteBuffer in, int offset, int length, ByteBuffer out, boolean reset) { return 0; }
                public int channelMask(long h) { return 0x2d63f << 2; }
                public void release(long h) {}
            });
        try {
            decoder.sampleRate = 48000;
            decoder.channelCount = 12;
            decoder.channelMask = 0x2d63f << 2;
            Format pcm = renderer.getOutputFormat(decoder);
            assertEquals(48000, pcm.sampleRate);
            assertEquals(12, pcm.channelCount);
            assertEquals(0x2d63f << 2, pcm.channelMask);
            assertEquals(C.ENCODING_PCM_FLOAT, pcm.pcmEncoding);
        } finally { decoder.release(); }
    }
}
