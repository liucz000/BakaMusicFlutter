package com.ryanheise.just_audio;

import android.content.Context;
import android.os.Handler;
import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.common.MimeTypes;
import androidx.media3.decoder.CryptoConfig;
import androidx.media3.decoder.DecoderException;
import androidx.media3.exoplayer.audio.AudioRendererEventListener;
import androidx.media3.exoplayer.audio.AudioSink;
import androidx.media3.exoplayer.audio.DecoderAudioRenderer;

final class BakaAv3aAudioRenderer extends DecoderAudioRenderer<BakaAv3aDecoder> {
    static final String MIME = "audio/av3a";
    private final Context context;
    BakaAv3aAudioRenderer(Context context, Handler handler, AudioRendererEventListener listener, AudioSink sink) {
        super(handler, listener, sink);
        this.context = context.getApplicationContext();
    }
    @Override public String getName() { return "BakaAv3aAudioRenderer"; }
    @Override protected int supportsFormatInternal(Format format) {
        if (!MIME.equals(format.sampleMimeType)) return C.FORMAT_UNSUPPORTED_TYPE;
        if (format.drmInitData != null) return C.FORMAT_UNSUPPORTED_DRM;
        if (format.channelCount < 1 || format.channelCount > 16 || format.sampleRate <= 0
                || format.channelMask == Format.NO_VALUE || Integer.bitCount(format.channelMask) != format.channelCount)
            return C.FORMAT_UNSUPPORTED_SUBTYPE;
        return sinkSupportsFormat(pcmFormat(format.sampleRate, format.channelCount, format.channelMask))
            ? C.FORMAT_HANDLED : C.FORMAT_EXCEEDS_CAPABILITIES;
    }
    @Override protected BakaAv3aDecoder createDecoder(Format format, CryptoConfig crypto) throws DecoderException {
        if (crypto != null) throw new DecoderException("AV3A software decoder cannot decrypt DRM packets");
        return new BakaAv3aDecoder(context, format);
    }
    @Override protected Format getOutputFormat(BakaAv3aDecoder decoder) {
        return pcmFormat(decoder.sampleRate, decoder.channelCount, decoder.channelMask);
    }
    private static Format pcmFormat(int rate, int channels, int mask) {
        return new Format.Builder().setSampleMimeType(MimeTypes.AUDIO_RAW)
            .setSampleRate(rate).setChannelCount(channels).setChannelMask(mask).setPcmEncoding(C.ENCODING_PCM_FLOAT).build();
    }
}
