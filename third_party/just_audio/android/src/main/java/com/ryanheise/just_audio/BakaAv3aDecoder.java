package com.ryanheise.just_audio;

import androidx.media3.common.Format;
import androidx.media3.decoder.DecoderException;
import androidx.media3.decoder.DecoderInputBuffer;
import androidx.media3.decoder.SimpleDecoder;
import androidx.media3.decoder.SimpleDecoderOutputBuffer;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;

/** PCM never crosses Dart. Media3 owns the bounded queues and decoding thread. */
final class BakaAv3aDecoder extends SimpleDecoder<DecoderInputBuffer, SimpleDecoderOutputBuffer, DecoderException> {
    static final int MAX_PCM_BYTES = 1024 * 16 * 4;
    interface Bridge {
        long create() throws IOException;
        long decode(long handle, ByteBuffer input, int offset, int length, ByteBuffer output, boolean reset) throws IOException;
        void release(long handle);
    }
    private static final class NativeBridge implements Bridge {
        private final android.content.Context context;
        NativeBridge(android.content.Context context) { this.context = context.getApplicationContext(); }
        static { System.loadLibrary("baka_ffi"); }
        public long create() throws IOException { byte[][] assets = BakaAv3aAssets.load(context);
            return nativeCreate(assets[0], assets[1]); }
        public long decode(long h, ByteBuffer in, int offset, int length, ByteBuffer out, boolean reset) throws IOException {
            return nativeDecode(h, in, offset, length, out, reset);
        }
        public void release(long handle) { nativeRelease(handle); }
    }
    private final Bridge bridge;
    private long handle;
    volatile int sampleRate;
    volatile int channelCount;
    final int channelMask;

    BakaAv3aDecoder(android.content.Context context, Format format) throws DecoderException { this(format, new NativeBridge(context)); }
    BakaAv3aDecoder(Format format, Bridge bridge) throws DecoderException {
        super(new DecoderInputBuffer[2], new SimpleDecoderOutputBuffer[2]);
        this.bridge = bridge;
        sampleRate = format.sampleRate;
        channelCount = format.channelCount;
        channelMask = format.channelMask;
        try {
            handle = bridge.create();
            if (handle == 0) throw new IOException("Cannot create AV3A decoder");
            setInitialInputBufferSize(64 * 1024);
        } catch (IOException | RuntimeException error) {
            release();
            throw new DecoderException("AV3A decoder initialization failed", error);
        }
    }
    @Override public String getName() { return "baka-av3a-rust"; }
    @Override protected DecoderInputBuffer createInputBuffer() {
        return new DecoderInputBuffer(DecoderInputBuffer.BUFFER_REPLACEMENT_MODE_DIRECT);
    }
    @Override protected SimpleDecoderOutputBuffer createOutputBuffer() {
        return new SimpleDecoderOutputBuffer(this::releaseOutputBuffer);
    }
    @Override protected DecoderException createUnexpectedDecodeException(Throwable error) {
        return new DecoderException("AV3A decoding failed", error);
    }
    @Override protected DecoderException decode(DecoderInputBuffer input, SimpleDecoderOutputBuffer output, boolean reset) {
        try {
            ByteBuffer packet = input.data;
            if (packet == null || !packet.isDirect() || input.isEncrypted())
                throw new IOException("Invalid AV3A packet buffer");
            ByteBuffer pcm = output.init(input.timeUs, MAX_PCM_BYTES).order(ByteOrder.LITTLE_ENDIAN);
            long result = bridge.decode(handle, packet, packet.position(), packet.remaining(), pcm, reset);
            int size = (int)(result & 0x00ffffffL);
            if (size < 0 || size > MAX_PCM_BYTES) throw new IOException("Invalid AV3A PCM size");
            pcm.position(0);
            pcm.limit(size);
            sampleRate = (int)(result >>> 32);
            channelCount = (int)((result >>> 24) & 255);
            if (sampleRate <= 0 || channelCount <= 0 || channelCount > 16 || size != 1024 * channelCount * 4
                    || (channelMask != Format.NO_VALUE && Integer.bitCount(channelMask) != channelCount))
                throw new IOException("Invalid AV3A PCM layout");
            return null;
        } catch (IOException | RuntimeException error) {
            return new DecoderException("AV3A decoding failed", error);
        }
    }
    @Override public void release() {
        super.release(); // Joins the decode thread before releasing native memory.
        if (handle != 0) { bridge.release(handle); handle = 0; }
    }
    private static native long nativeCreate(byte[] model, byte[] lsf) throws IOException;
    private static native long nativeDecode(long handle, ByteBuffer input, int offset, int length, ByteBuffer output, boolean reset) throws IOException;
    private static native void nativeRelease(long handle);
}
