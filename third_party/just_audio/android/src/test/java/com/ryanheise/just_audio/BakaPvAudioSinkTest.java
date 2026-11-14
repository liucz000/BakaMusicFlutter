package com.ryanheise.just_audio;

import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.exoplayer.audio.AudioSink;
import java.lang.reflect.Proxy;
import java.nio.ByteBuffer;
import org.junit.Test;
import static org.junit.Assert.*;

public class BakaPvAudioSinkTest {
    @Test public void readsBorrowedPcmOnceAcrossPartialWritesAndDoesNotConvertFloat() throws Exception {
        int[] writes = {0}, observations = {0}, resets = {0};
        AudioSink original = (AudioSink) Proxy.newProxyInstance(getClass().getClassLoader(),
            new Class<?>[]{AudioSink.class}, (proxy, method, args) -> {
                if (method.getName().equals("handleBuffer")) {
                    ByteBuffer buffer = (ByteBuffer) args[0];
                    assertEquals(123456L, ((Long)args[1]).longValue());
                    if (++writes[0] == 1) { buffer.position(buffer.position() + 4); return false; }
                    buffer.position(buffer.limit()); return true;
                }
                return null;
            });
        BakaPvAudioSink tap = new BakaPvAudioSink(original, new BakaPvAudioSink.Observer() {
            public void feed(ByteBuffer buffer, Format format, long time) {
                observations[0]++;
                assertEquals(C.ENCODING_PCM_FLOAT, format.pcmEncoding);
                assertEquals(4, buffer.position());
                assertEquals(8, buffer.remaining());
                assertEquals(123456, time);
            }
            public void reset() { resets[0]++; }
        });
        tap.configure(new Format.Builder().setSampleMimeType("audio/raw").setSampleRate(96000)
            .setChannelCount(2).setPcmEncoding(C.ENCODING_PCM_FLOAT).build(), 0, null);
        ByteBuffer pcm = ByteBuffer.allocateDirect(12); pcm.position(4);
        assertFalse(tap.handleBuffer(pcm,123456,1));
        assertTrue(tap.handleBuffer(pcm,123456,1));
        assertEquals(1, observations[0]);
        assertEquals(2, writes[0]);
        tap.flush();
        assertEquals(2, resets[0]);
    }

    @Test public void encodedOffloadBypassesAnalysisAndStillReachesOriginalSink() throws Exception {
        int[] observations = {0}, writes = {0};
        AudioSink original = (AudioSink) Proxy.newProxyInstance(getClass().getClassLoader(),
            new Class<?>[]{AudioSink.class}, (proxy, method, args) -> {
                if (method.getName().equals("handleBuffer")) { writes[0]++; return true; }
                return null;
            });
        BakaPvAudioSink tap = new BakaPvAudioSink(original, new BakaPvAudioSink.Observer() {
            public void feed(ByteBuffer buffer, Format format, long time) { observations[0]++; }
            public void reset() {}
        });
        tap.configure(new Format.Builder().setSampleMimeType("audio/ac3").setChannelCount(6).setSampleRate(48000).build(),0,null);
        assertTrue(tap.handleBuffer(ByteBuffer.allocateDirect(16),0,1));
        assertEquals(0, observations[0]);
        assertEquals(1, writes[0]);
    }
}
