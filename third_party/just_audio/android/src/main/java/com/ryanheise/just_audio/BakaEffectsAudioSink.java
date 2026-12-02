package com.ryanheise.just_audio;

import androidx.annotation.Keep;
import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.common.MimeTypes;
import androidx.media3.exoplayer.audio.AudioOffloadSupport;
import androidx.media3.exoplayer.audio.AudioSink;
import androidx.media3.exoplayer.audio.ForwardingAudioSink;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;

/** The platform keeps source IO, decoding, focus and transport. Rust owns DSP. */
@Keep
final class BakaEffectsAudioSink extends ForwardingAudioSink {
    interface Backend {
        boolean enabled();
        long create(Format format);
        int process(long handle, ByteBuffer input, int offset, int length, ByteBuffer output);

        void release(long handle);
    }
    private static final class Native implements Backend {
        private static boolean loaded;
        static {
            try { System.loadLibrary("baka_ffi"); loaded = true; }
            catch (LinkageError error) {android.util.Log.w("BakaEffects", "Native effects unavailable",error);}
        }
        public boolean enabled() { return loaded && nativeEnabled(); }
        public long create(Format f) { return loaded ? nativeCreate(f.sampleRate, f.channelCount, f.pcmEncoding) : 0; }
        public int process(long h, ByteBuffer in, int offset, int length, ByteBuffer out) { return nativeProcess(h,in,offset,length,out); }
        public void release(long h) { nativeRelease(h); }
    }
    private final Backend backend;
    private final ByteBuffer output = ByteBuffer.allocateDirect(65536).order(ByteOrder.LITTLE_ENDIAN);
    private AudioSinkConfig inputConfig;
    private long handle;
    private int alignment;
    private boolean configurePending, hasInput, drainDone, reported, bypassPending;
    private long outputTimeUs;
    private ByteBuffer activeInput;
    private int inputStartPosition;

    BakaEffectsAudioSink(AudioSink sink) { this(sink,new Native()); }
    BakaEffectsAudioSink(AudioSink sink, Backend backend) {
        super(sink); this.backend=backend; output.limit(0);
    }
    @Override public boolean supportsFormat(Format format) { return getFormatSupport(format) != SINK_FORMAT_UNSUPPORTED; }
    @Override public int getFormatSupport(Format format) {
        if (!backend.enabled()) return super.getFormatSupport(format);
        // An encoded bypass would evade PCM processing entirely.
        if (!MimeTypes.AUDIO_RAW.equals(format.sampleMimeType)) return SINK_FORMAT_UNSUPPORTED;
        if (supported(format)) return SINK_FORMAT_SUPPORTED_DIRECTLY;
        return super.getFormatSupport(format);
    }
    @Override public AudioOffloadSupport getFormatOffloadSupport(Format format) {
        return backend.enabled() ? AudioOffloadSupport.DEFAULT_UNSUPPORTED : super.getFormatOffloadSupport(format);
    }
    private static int bytes(int encoding) {
        return switch (encoding) {
            case C.ENCODING_PCM_8BIT -> 1;
            case C.ENCODING_PCM_16BIT, C.ENCODING_PCM_16BIT_BIG_ENDIAN -> 2;
            case C.ENCODING_PCM_24BIT, C.ENCODING_PCM_24BIT_BIG_ENDIAN -> 3;
            case C.ENCODING_PCM_FLOAT, C.ENCODING_PCM_FLOAT_BIG_ENDIAN,
                 C.ENCODING_PCM_32BIT, C.ENCODING_PCM_32BIT_BIG_ENDIAN -> 4;
            default -> 0;
        };
    }
    private static boolean supported(Format f) {
        return MimeTypes.AUDIO_RAW.equals(f.sampleMimeType) && bytes(f.pcmEncoding)>0
            && f.sampleRate>=8000 && f.sampleRate<=384000 && f.channelCount>=1 && f.channelCount<=16;
    }
    @Override public void configure(AudioSinkConfig config) throws AudioSink.ConfigurationException {
        clear(); inputConfig=config; configurePending=false;
        android.util.Log.i("BakaEffects","PCM route enabled="+backend.enabled()+" mime="+config.format.sampleMimeType
            +" rate="+config.format.sampleRate+" channels="+config.format.channelCount+" encoding="+config.format.pcmEncoding);
        if (backend.enabled() && !supported(config.format)) throw new ConfigurationException("Audio effects format unsupported",config.format);
        if (backend.enabled() && supported(config.format)) {
            handle=backend.create(config.format);
            if (handle<0) {handle=0;throw new ConfigurationException("Audio effects could not initialize",config.format);}
        }
        alignment=bytes(config.format.pcmEncoding)*config.format.channelCount;
        if (handle==0) {super.configure(config);return;}
        Format processedFormat=config.format.buildUpon().setPcmEncoding(C.ENCODING_PCM_FLOAT).build();
        try {
            super.configure(withProcessedFormat(config, processedFormat));
        } catch (ConfigurationException failure) {clear();throw failure;}
        android.util.Log.i("BakaEffects","Configured rate="+config.format.sampleRate+" channels="+config.format.channelCount);
    }
    // Media3 1.11.1 buildUpon() cannot replace the format. Preserve the incoming
    // legacy buffer override until format replacement is supported by its builder.
    @SuppressWarnings("deprecation")
    private static AudioSinkConfig withProcessedFormat(AudioSinkConfig config, Format format) {
        return new AudioSinkConfig.Builder(format)
            .setOutputChannelMapping(config.outputChannelMapping)
            .setPreferredBufferSizeOverride(config.preferredBufferSizeOverride)
            .setTimeline(config.timeline)
            .setMediaPeriodId(config.mediaPeriodId).build();
    }
    private void ensureConfigured() throws WriteException {
        if (configurePending && inputConfig!=null) {
            try {configure(inputConfig);} catch (ConfigurationException failure) {throw failed();}
        }
    }
    private WriteException failed() { return new WriteException(-1000,inputConfig.format,false); }
    private boolean send() throws InitializationException,WriteException {
        if (!output.hasRemaining()) return true;
        boolean complete=super.handleBuffer(output,outputTimeUs,1);
        if (complete && output.hasRemaining()) throw failed();
        return !output.hasRemaining();
    }
    private void produced(int size) throws WriteException {
        if (size<0 || size>output.capacity() || size%(inputConfig.format.channelCount*4)!=0) throw failed();
        output.position(0);output.limit(size);
    }
    @Override public boolean handleBuffer(ByteBuffer input,long timeUs,int accessUnits) throws InitializationException,WriteException {
        ensureConfigured();
        // Negotiate float PCM on a complete buffer boundary. Never discard an
        // unfinished downstream bypass buffer when a preference changes live.
        if (handle==0 && !bypassPending && backend.enabled() && inputConfig!=null
            && supported(inputConfig.format)) {
            try {configure(inputConfig);} catch (ConfigurationException failure) {throw failed();}
        }
        if (handle==0) {
            boolean consumed=super.handleBuffer(input,timeUs,accessUnits);
            bypassPending=!consumed;
            return consumed;
        }
        if (!input.isDirect() || alignment<=0 || input.remaining()%alignment!=0 || drainDone) throw failed();
        if (activeInput!=input) {activeInput=input;inputStartPosition=input.position();}
        if (!send()) return false;
        // Bound work and memory even when a decoder returns a very large buffer.
        if (input.hasRemaining()) {
            int count=Math.min(input.remaining()/alignment,1024)*alignment;
            output.clear();
            outputTimeUs=timeUs+(input.position()-inputStartPosition)/alignment*1000000L/inputConfig.format.sampleRate;
            int size=backend.process(handle,input,input.position(),count,output);
            if (size!=count/bytes(inputConfig.format.pcmEncoding)*4) throw failed();
            produced(size);
            input.position(input.position()+count);hasInput=true;
            if (!reported && size>0) {reported=true;android.util.Log.i("BakaEffects","PCM processed rate="+inputConfig.format.sampleRate+" channels="+inputConfig.format.channelCount);}
            if (!send()) return false;
        }
        if (!input.hasRemaining()) activeInput=null;
        return !input.hasRemaining();
    }
    @Override public void playToEndOfStream() throws WriteException {
        if (handle==0) {super.playToEndOfStream();return;}
        try {
            if (!send()) return;
            drainDone=true;
            super.playToEndOfStream();
        } catch (InitializationException failure) {throw failed();}
    }
    @Override public boolean isEnded() { return (handle==0 || drainDone) && !output.hasRemaining() && super.isEnded(); }
    @Override public boolean hasPendingData() { return output.hasRemaining() || (handle!=0 && hasInput && !drainDone) || super.hasPendingData(); }
    private void clear() {
        if (handle>0) backend.release(handle);
        handle=0;output.clear();output.limit(0);hasInput=false;drainDone=false;reported=false;bypassPending=false;
        activeInput=null;inputStartPosition=0;
    }
    @Override public void flush() { super.flush();clear();configurePending=inputConfig!=null; }
    @Override public void handleDiscontinuity() {
        super.handleDiscontinuity();clear();configurePending=inputConfig!=null;
    }
    @Override public void reset() { super.reset();clear();inputConfig=null;configurePending=false; }
    @Override public void release() {clear();super.release();}

    private static native boolean nativeEnabled();
    private static native long nativeCreate(int rate,int channels,int encoding);
    private static native int nativeProcess(long handle,ByteBuffer input,int offset,int length,ByteBuffer output);
    private static native void nativeRelease(long handle);
}
