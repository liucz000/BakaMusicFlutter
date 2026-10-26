package com.ryanheise.just_audio;

import androidx.media3.common.Format;
import androidx.media3.decoder.DecoderInputBuffer;
import androidx.media3.decoder.SimpleDecoderOutputBuffer;
import java.nio.ByteBuffer;
import org.junit.Test;
import static org.junit.Assert.*;

public class BakaAc4DecoderTest {
    private static final class FakeBridge implements BakaAc4Decoder.Bridge {
        int creations, releases, calls;
        volatile boolean reset;
        public long create() { creations++; return 7; }
        public long decode(long h, ByteBuffer input, int offset, int length, ByteBuffer output, boolean reset) {
            assertEquals(7, h);
            assertEquals(1, offset);
            assertEquals(2, length);
            this.reset = reset;
            calls++;
            for (int i = 0; i < 4; i++) output.putFloat(i * 0.1f);
            return (51200L << 32) | (2L << 24) | 16;
        }
        public void release(long h) { assertEquals(7, h); releases++; }
    }
    private void queue(BakaAc4Decoder decoder, long time) throws Exception {
        DecoderInputBuffer input = null;
        for (int i = 0; i < 2000 && input == null; i++) {
            input = decoder.dequeueInputBuffer();
            if (input == null) Thread.sleep(1);
        }
        assertNotNull(input);
        input.data.put(new byte[] {99, 1, 2});
        input.flip();
        input.data.position(1);
        input.timeUs = time;
        decoder.queueInputBuffer(input);
    }
    private SimpleDecoderOutputBuffer output(BakaAc4Decoder decoder) throws Exception {
        SimpleDecoderOutputBuffer output = null;
        for (int i = 0; i < 2000 && output == null; i++) {
            output = decoder.dequeueOutputBuffer();
            if (output == null) Thread.sleep(1);
        }
        assertNotNull(output);
        return output;
    }
    @Test public void preservesTimeAndNativeLayoutAndReleasesAfterFlush() throws Exception {
        FakeBridge bridge = new FakeBridge();
        BakaAc4Decoder decoder = new BakaAc4Decoder(new Format.Builder().setSampleRate(48000).setChannelCount(2).build(), bridge);
        try {
            queue(decoder, 123456);
            SimpleDecoderOutputBuffer out = output(decoder);
            assertEquals(123456, out.timeUs);
            assertEquals(16, out.data.remaining());
            assertEquals(51200, decoder.sampleRate);
            assertEquals(2, decoder.channelCount);
            out.release();
            decoder.flush();
            queue(decoder, 987654);
            out = output(decoder);
            assertEquals(987654, out.timeUs);
            assertTrue(bridge.reset);
            out.release();
        } finally { decoder.release(); }
        decoder.release();
        assertEquals(1, bridge.creations);
        assertEquals(1, bridge.releases);
        assertEquals(2, bridge.calls);
    }
}
