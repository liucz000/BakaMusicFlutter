package com.ryanheise.just_audio;

import android.media.MediaFormat;
import android.util.Log;
import androidx.media3.common.C;
import androidx.media3.common.MimeTypes;
import androidx.media3.exoplayer.mediacodec.MediaCodecAdapter;
import java.io.IOException;
import java.util.Locale;

/** Negotiates the affected decoder's output before any PCM reaches the sink. */
final class BakaCodecAdapterFactory implements MediaCodecAdapter.Factory {
    private final MediaCodecAdapter.Factory delegate;

    BakaCodecAdapterFactory(MediaCodecAdapter.Factory delegate) {
        this.delegate = delegate;
    }

    @Override public MediaCodecAdapter createAdapter(MediaCodecAdapter.Configuration config)
            throws IOException {
        if (MimeTypes.AUDIO_FLAC.equals(config.format.sampleMimeType)
                && isSamsungFlac(config.codecInfo.name)) {
            // Samsung's FLAC float route produced static and repeated ~213 ms
            // timestamp drift on SM-S948U. Request integer output explicitly;
            // never reinterpret bytes or relabel an already decoded buffer.
            config.mediaFormat.setInteger(MediaFormat.KEY_PCM_ENCODING, C.ENCODING_PCM_16BIT);
            Log.i("BakaCodec", "Requesting PCM16 for " + config.codecInfo.name);
        }
        return delegate.createAdapter(config);
    }

    private static boolean isSamsungFlac(String name) {
        String lower = name.toLowerCase(Locale.ROOT);
        return lower.startsWith("c2.sec.flac.") || lower.startsWith("omx.sec.flac.");
    }
}
