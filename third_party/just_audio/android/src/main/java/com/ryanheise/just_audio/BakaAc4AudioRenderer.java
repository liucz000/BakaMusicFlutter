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
import androidx.media3.exoplayer.mediacodec.MediaCodecInfo;
import androidx.media3.exoplayer.mediacodec.MediaCodecUtil;

final class BakaAc4AudioRenderer extends DecoderAudioRenderer<BakaAc4Decoder> {
    private final BakaAc4Policy policy;
    private final Context context;
    BakaAc4AudioRenderer(Context context, Handler handler, AudioRendererEventListener listener, AudioSink sink, BakaAc4Policy policy) {
        super(handler, listener, sink);
        this.context = context.getApplicationContext();
        this.policy = policy;
    }
    @Override public String getName() { return "BakaAc4AudioRenderer"; }
    @Override protected int supportsFormatInternal(Format format) {
        if (!MimeTypes.AUDIO_AC4.equals(format.sampleMimeType)) return C.FORMAT_UNSUPPORTED_TYPE;
        if (format.drmInitData != null) return C.FORMAT_UNSUPPORTED_DRM;
        BakaAc4Policy.Capability capability = platformCapability(format);
        if (!policy.useSoftware(format.sampleMimeType, false, capability)) return C.FORMAT_UNSUPPORTED_SUBTYPE;
        // An A-JOC track may advertise its 21 reconstructed signals. They are
        // rendered to twelve speakers by Rust, not sent as 21-channel PCM.
        int channels = format.channelCount > 12 ? 12 : (format.channelCount > 0 ? format.channelCount : 2);
        int mask = format.channelCount > 12 ? 0x2d63f << 2 : format.channelMask;
        return sinkSupportsFormat(pcmFormat(format.sampleRate > 0 ? format.sampleRate : 48000,
            channels, mask)) ? C.FORMAT_HANDLED : C.FORMAT_EXCEEDS_CAPABILITIES;
    }
    private BakaAc4Policy.Capability platformCapability(Format format) {
        try {
            for (MediaCodecInfo info : MediaCodecUtil.getDecoderInfos(MimeTypes.AUDIO_AC4, false, false)) {
                if (info.isFormatSupported(context, format)) return BakaAc4Policy.Capability.SUPPORTED;
            }
            return BakaAc4Policy.Capability.UNSUPPORTED;
        } catch (MediaCodecUtil.DecoderQueryException | RuntimeException error) {
            return BakaAc4Policy.Capability.UNKNOWN;
        }
    }
    @Override protected BakaAc4Decoder createDecoder(Format format, CryptoConfig crypto) throws DecoderException {
        if (crypto != null) throw new DecoderException("AC-4 software decoder cannot decrypt DRM packets");
        return new BakaAc4Decoder(format);
    }
    @Override protected Format getOutputFormat(BakaAc4Decoder decoder) {
        return pcmFormat(decoder.sampleRate, decoder.channelCount, decoder.channelMask);
    }
    private static Format pcmFormat(int rate, int channels, int channelMask) {
        return new Format.Builder().setSampleMimeType(MimeTypes.AUDIO_RAW)
            .setSampleRate(rate).setChannelCount(channels).setChannelMask(channelMask)
            .setPcmEncoding(C.ENCODING_PCM_FLOAT).build();
    }
}
