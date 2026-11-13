package com.ryanheise.just_audio;

import androidx.media3.common.C;
import androidx.media3.common.DataReader;
import androidx.media3.common.Format;
import androidx.media3.common.util.ParsableByteArray;
import androidx.media3.common.util.Util;
import androidx.media3.extractor.DefaultExtractorInput;
import androidx.media3.extractor.Extractor;
import androidx.media3.extractor.ExtractorOutput;
import androidx.media3.extractor.PositionHolder;
import androidx.media3.extractor.SeekMap;
import androidx.media3.extractor.TrackOutput;
import androidx.media3.extractor.wav.WavExtractor;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.util.Arrays;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;
import static org.junit.Assert.*;

/** Exercises the real Media3 extractor with the same WAV headers checked by Rust. */
@RunWith(RobolectricTestRunner.class)
@Config(manifest = Config.NONE, sdk = 35)
public class BakaDtsxWavTest {
    private static final class Output implements ExtractorOutput, TrackOutput {
        Format format;
        final ByteArrayOutputStream pcm = new ByteArrayOutputStream();
        public TrackOutput track(int id, int type) { return this; }
        public void endTracks() {}
        public void seekMap(SeekMap map) {}
        public void format(Format format) { this.format = format; }
        public int sampleData(DataReader input, int length, boolean allowEnd, int part)
                throws java.io.IOException {
            byte[] buffer = new byte[length];
            int count = input.read(buffer, 0, length);
            if (count > 0) pcm.write(buffer, 0, count);
            return count;
        }
        public void sampleData(ParsableByteArray data, int length, int part) {
            pcm.write(data.getData(), data.getPosition(), length);
            data.skipBytes(length);
        }
        public void sampleMetadata(long time, int flags, int size, int offset, CryptoData crypto) {}
    }

    @Test public void extractsNativeFloatChannelsAndExplicitSpeakerMasks() throws Exception {
        for (boolean heights : new boolean[] {false, true}) {
            byte[] wav;
            try (InputStream resource = getClass().getResourceAsStream(
                    heights ? "/dtsx514.wav" : "/dtsx51.wav")) {
                assertNotNull(resource);
                wav = resource.readAllBytes();
            }
            ByteArrayInputStream bytes = new ByteArrayInputStream(wav);
            DefaultExtractorInput input = new DefaultExtractorInput(bytes::read, 0, wav.length);
            WavExtractor extractor = new WavExtractor();
            Output output = new Output();
            extractor.init(output);
            PositionHolder seek = new PositionHolder();
            try {
                assertTrue(extractor.sniff(input));
                input.resetPeekPosition();
                int result = Extractor.RESULT_CONTINUE;
                for (int i = 0; i < 20 && result != Extractor.RESULT_END_OF_INPUT; i++) {
                    result = extractor.read(input, seek);
                    assertNotEquals(Extractor.RESULT_SEEK, result);
                }
                assertEquals(Extractor.RESULT_END_OF_INPUT, result);
                assertNotNull(output.format);
                assertEquals(heights ? 10 : 6, output.format.channelCount);
                assertEquals(48000, output.format.sampleRate);
                assertEquals(C.ENCODING_PCM_FLOAT, output.format.pcmEncoding);
                int androidMask = (heights ? 0x2d60f : 0x60f) << 2;
                assertEquals(androidMask, output.format.channelMask);
                assertEquals(androidMask, Util.getAudioTrackChannelConfig(output.format));
                assertArrayEquals(Arrays.copyOfRange(wav, 68, wav.length), output.pcm.toByteArray());
            } finally { extractor.release(); }
        }
    }
}
