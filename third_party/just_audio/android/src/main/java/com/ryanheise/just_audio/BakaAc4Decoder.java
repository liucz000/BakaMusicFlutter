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
final class BakaAc4Decoder extends SimpleDecoder<DecoderInputBuffer, SimpleDecoderOutputBuffer, DecoderException> {
    static final int MAX_PCM_BYTES = 2048 * 12 * 4;
    interface Bridge {
        long create() throws IOException;
        long decode(long handle, ByteBuffer input, int offset, int length, ByteBuffer output, boolean reset) throws IOException;
        int channelMask(long handle) throws IOException;
        void release(long handle);
    }
    private static final class NativeBridge implements Bridge {
        static { System.loadLibrary("baka_ffi"); }
        public long create() throws IOException { return nativeCreate(); }
        public long decode(long h, ByteBuffer in, int offset, int length, ByteBuffer out, boolean reset) throws IOException {
            return nativeDecode(h, in, offset, length, out, reset);
        }
        public void release(long handle) { nativeRelease(handle); }
        public int channelMask(long handle) throws IOException { return nativeChannelMask(handle); }
    }
    private final Bridge bridge;
    private long handle;
    volatile int sampleRate;
    volatile int channelCount;
    volatile int channelMask;

    BakaAc4Decoder(Format format) throws DecoderException { this(format, new NativeBridge()); }
    BakaAc4Decoder(Format format, Bridge bridge) throws DecoderException {
        super(new DecoderInputBuffer[2], new SimpleDecoderOutputBuffer[2]);
        this.bridge = bridge;
        sampleRate = format.sampleRate;
        channelCount = format.channelCount;
        channelMask = Format.NO_VALUE;
        try {
            handle = bridge.create();
            if (handle == 0) throw new IOException("Cannot create AC-4 decoder");
            setInitialInputBufferSize(64 * 1024);
        } catch (IOException | RuntimeException error) {
            release();
            throw new DecoderException("AC-4 decoder initialization failed", error);
        }
    }
    @Override public String getName() { return "baka-ac4-rust"; }
    @Override protected DecoderInputBuffer createInputBuffer() {
        return new DecoderInputBuffer(DecoderInputBuffer.BUFFER_REPLACEMENT_MODE_DIRECT);
    }
    @Override protected SimpleDecoderOutputBuffer createOutputBuffer() {
        return new SimpleDecoderOutputBuffer(this::releaseOutputBuffer);
    }
    @Override protected DecoderException createUnexpectedDecodeException(Throwable error) {
        return new DecoderException("AC-4 decoding failed", error);
    }
    @Override protected DecoderException decode(DecoderInputBuffer input, SimpleDecoderOutputBuffer output, boolean reset) {
        try {
            ByteBuffer packet = input.data;
            if (packet == null || !packet.isDirect() || input.isEncrypted())
                throw new IOException("Invalid AC-4 packet buffer");
            ByteBuffer pcm = output.init(input.timeUs, MAX_PCM_BYTES).order(ByteOrder.LITTLE_ENDIAN);
            long result = bridge.decode(handle, packet, packet.position(), packet.remaining(), pcm, reset);
            int size = (int)(result & 0x00ffffffL);
            if (size < 0 || size > MAX_PCM_BYTES) throw new IOException("Invalid AC-4 PCM size");
            pcm.position(0);
            pcm.limit(size);
            if (size == 0) {
                output.shouldBeSkipped = true; // Waiting for an iframe after initialization/seek.
            } else {
                sampleRate = (int)(result >>> 32);
                channelCount = (int)((result >>> 24) & 255);
                channelMask = bridge.channelMask(handle);
                if (sampleRate <= 0 || channelCount <= 0 || channelCount > 12 || size % (channelCount * 4) != 0)
                    throw new IOException("Invalid AC-4 PCM layout");
                if (channelMask <= 0 || Integer.bitCount(channelMask) != channelCount)
                    throw new IOException("Invalid AC-4 speaker mask");
            }
            return null;
        } catch (IOException | RuntimeException error) {
            return new DecoderException("AC-4 decoding failed", error);
        }
    }
    @Override public void release() {
        super.release(); // Joins the decode thread before releasing native memory.
        if (handle != 0) { bridge.release(handle); handle = 0; }
    }
    private static native long nativeCreate() throws IOException;
    private static native long nativeDecode(long handle, ByteBuffer input, int offset, int length, ByteBuffer output, boolean reset) throws IOException;
    private static native void nativeRelease(long handle);
    private static native int nativeChannelMask(long handle) throws IOException;
}
