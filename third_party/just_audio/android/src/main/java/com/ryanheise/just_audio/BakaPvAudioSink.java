package com.ryanheise.just_audio;

import androidx.annotation.Keep;
import androidx.media3.common.Format;
import androidx.media3.exoplayer.audio.AudioSink;
import androidx.media3.exoplayer.audio.ForwardingAudioSink;
import java.nio.ByteBuffer;

/** Observes borrowed decoded PCM without modifying format, samples or position.
 * Encoded offload/passthrough stays untouched and supplies no invented analysis. */
@Keep
final class BakaPvAudioSink extends ForwardingAudioSink {
    private static volatile boolean available = true;
    static {
        try { System.loadLibrary("baka_ffi"); }
        catch (LinkageError error) { available = false; }
    }
    private Format format;
    private ByteBuffer observed;
    private long observedTime = Long.MIN_VALUE;
    private int observedLimit = -1;
    interface Observer {
        void feed(ByteBuffer buffer, Format format, long timeUs);
        void reset();
    }
    private final Observer observer;
    private static final Observer NATIVE = new Observer() {
        public void feed(ByteBuffer buffer, Format format, long timeUs) {
            if (available) nativeFeed(buffer, buffer.position(), buffer.remaining(), format.sampleRate,
                format.channelCount, format.pcmEncoding, timeUs);
        }
        public void reset() { if (available) nativeReset(); }
    };

    BakaPvAudioSink(AudioSink sink) { this(sink, NATIVE); }
    BakaPvAudioSink(AudioSink sink, Observer observer) { super(sink); this.observer = observer; }

    @Override public void configure(AudioSink.AudioSinkConfig config) throws AudioSink.ConfigurationException {
        super.configure(config);
        format = config.format;
        clearObservation();
    }

    private void clearObservation() {
        observed = null; observedTime = Long.MIN_VALUE; observedLimit = -1;
        try { observer.reset(); } catch (RuntimeException | LinkageError error) { available = false; }
    }

    @Override public boolean handleBuffer(ByteBuffer buffer, long timeUs, int accessUnits)
            throws AudioSink.InitializationException, AudioSink.WriteException {
        if (format != null && "audio/raw".equals(format.sampleMimeType)
                && buffer.isDirect() && buffer.hasRemaining()
                && (buffer != observed || timeUs != observedTime || buffer.limit() != observedLimit)) {
            observed = buffer; observedTime = timeUs; observedLimit = buffer.limit();
            try {
                observer.feed(buffer, format, timeUs);
            } catch (RuntimeException | LinkageError error) { available = false; }
        }
        return super.handleBuffer(buffer, timeUs, accessUnits);
    }

    @Override public void flush() { super.flush(); clearObservation(); }
    @Override public void reset() { super.reset(); clearObservation(); }

    private static native void nativeFeed(ByteBuffer buffer, int offset, int length,
        int rate, int channels, int encoding, long timeUs);
    private static native void nativeReset();
}
