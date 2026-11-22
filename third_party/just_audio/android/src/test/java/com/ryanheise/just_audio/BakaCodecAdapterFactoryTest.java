package com.ryanheise.just_audio;

import android.media.MediaFormat;
import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.common.MimeTypes;
import androidx.media3.exoplayer.mediacodec.MediaCodecAdapter;
import androidx.media3.exoplayer.mediacodec.MediaCodecInfo;
import java.io.IOException;
import java.lang.reflect.Proxy;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;
import static org.junit.Assert.*;

@RunWith(RobolectricTestRunner.class)
@Config(manifest = Config.NONE, sdk = 35)
public class BakaCodecAdapterFactoryTest {
    private static MediaCodecAdapter.Configuration configuration(String name, String mime) {
        MediaFormat media = MediaFormat.createAudioFormat(mime, 48000, 2);
        media.setInteger(MediaFormat.KEY_PCM_ENCODING, C.ENCODING_PCM_FLOAT);
        return MediaCodecAdapter.Configuration.createForAudioDecoding(
            MediaCodecInfo.newInstance(name, mime, mime, null, false, true, true, false, false),
            media, new Format.Builder().setSampleMimeType(mime).setSampleRate(48000)
                .setChannelCount(2).build(), null, null);
    }

    @Test public void negotiatesIntegerBeforeCreatingSamsungFlacCodec() throws Exception {
        for (String name : new String[]{"c2.sec.flac.decoder", "OMX.SEC.flac.dec", "C2.SEC.FLAC.DECODER"}) {
            MediaCodecAdapter.Configuration config = configuration(name, MimeTypes.AUDIO_FLAC);
            MediaCodecAdapter adapter = (MediaCodecAdapter) Proxy.newProxyInstance(
                getClass().getClassLoader(), new Class<?>[]{MediaCodecAdapter.class}, (p,m,a) -> null);
            BakaCodecAdapterFactory factory = new BakaCodecAdapterFactory(received -> {
                assertSame(config, received);
                assertEquals(C.ENCODING_PCM_16BIT, received.mediaFormat.getInteger(MediaFormat.KEY_PCM_ENCODING));
                assertEquals(48000, received.mediaFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE));
                assertEquals(2, received.mediaFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT));
                return adapter;
            });
            assertSame(adapter, factory.createAdapter(config));
        }
    }

    @Test public void preservesOtherDecodersAndRawPcmFloat() throws Exception {
        for (String[] source : new String[][]{
            {"c2.android.flac.decoder", MimeTypes.AUDIO_FLAC},
            {"c2.qti.flac.decoder", MimeTypes.AUDIO_FLAC},
            {"c2.sec.aac.decoder", MimeTypes.AUDIO_AAC},
            {"c2.android.raw.decoder", MimeTypes.AUDIO_RAW},
            {"c2.sec.flac.decoder", MimeTypes.AUDIO_RAW}}) {
            MediaCodecAdapter.Configuration config = configuration(source[0], source[1]);
            new BakaCodecAdapterFactory(received -> {
                assertSame(config, received);
                assertEquals(C.ENCODING_PCM_FLOAT, received.mediaFormat.getInteger(MediaFormat.KEY_PCM_ENCODING));
                return null;
            }).createAdapter(config);
        }
    }

    @Test public void preservesDelegateFailure() throws Exception {
        IOException failure = new IOException("codec unavailable");
        try {
            new BakaCodecAdapterFactory(config -> { throw failure; }).createAdapter(
                configuration("c2.sec.flac.decoder", MimeTypes.AUDIO_FLAC));
            fail("Expected original codec failure");
        } catch (IOException actual) {
            assertSame(failure, actual);
        }
    }
}
