package com.ryanheise.just_audio;

import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.common.util.ParsableByteArray;
import androidx.media3.extractor.Extractor;
import androidx.media3.extractor.ExtractorInput;
import androidx.media3.extractor.ExtractorOutput;
import androidx.media3.extractor.PositionHolder;
import androidx.media3.extractor.SeekMap;
import androidx.media3.extractor.SeekPoint;
import androidx.media3.extractor.TrackOutput;
import java.io.EOFException;
import java.io.IOException;

/** Rust indexes AV3A; Media3 owns the original FD/HTTP source and all timestamps. */
final class BakaAv3aExtractor implements Extractor {
    private static final int MAX_REQUEST = 8 * 1024 * 1024;
    private final Extractor[] defaults;
    private Extractor delegate;
    private ExtractorOutput output;
    private TrackOutput audio;
    private long handle;
    private int index;
    private boolean fallback;
    private long[] request;
    private static final class NativeLibrary { static { System.loadLibrary("baka_ffi"); } }
    BakaAv3aExtractor(Extractor[] defaults) { this.defaults = defaults; }

    @Override public boolean sniff(ExtractorInput input) throws IOException {
        // A tail moov cannot be inspected using sniff's forward-only peek API.
        // Claim finite MP4 temporarily, then delegate non-AV3A tracks unchanged.
        if (input.getLength() <= 0 || input.getLength() > 512L * 1024 * 1024) return false;
        byte[] header = new byte[8];
        try {
            return input.peekFully(header, 0, 8, true)
                && header[4] == 'f' && header[5] == 't' && header[6] == 'y' && header[7] == 'p';
        } catch (EOFException end) { return false; }
        finally { input.resetPeekPosition(); }
    }
    @Override public void init(ExtractorOutput output) { this.output = output; }

    @Override public int read(ExtractorInput input, PositionHolder seek) throws IOException {
        if (delegate != null) return delegate.read(input, seek);
        if (fallback) return selectDefault(input, seek);
        if (audio == null) {
            try {
                if (handle == 0) {
                    new NativeLibrary();
                    handle = nativeCreate(input.getLength());
                    if (handle == 0) throw new IOException("Cannot create AV3A index");
                }
                if (request == null) request = nativeRequest(handle);
                if (request.length != 0) {
                    if (position(input, request[0], seek)) return RESULT_SEEK;
                    nativeAccept(handle, read(input, request));
                    request = null;
                    return RESULT_CONTINUE;
                }
                long[] info = nativeInfo(handle);
                long[] first = nativeRange(handle, 0);
                if (position(input, first[0], seek)) return RESULT_SEEK;
                byte[] firstPacket = read(input, first);
                int channelMask = nativeChannelMask(firstPacket);
                long firstTimeUs = nativeTime(handle, 0, firstPacket);
                audio = output.track(0, C.TRACK_TYPE_AUDIO);
                audio.format(new Format.Builder().setSampleMimeType(BakaAv3aAudioRenderer.MIME)
                    .setSampleRate((int)info[0]).setChannelCount((int)info[1]).setChannelMask(channelMask).build());
                output.endTracks();
                output.seekMap(new SeekMap() {
                    public boolean isSeekable() { return true; }
                    public long getDurationUs() { return info[2]; }
                    // AV3A needs synthesis/noise history. Replay from the first
                    // packet; Media3 marks pre-target samples decode-only.
                    public SeekPoints getSeekPoints(long timeUs) {
                        return new SeekPoints(new SeekPoint(0, first[0]));
                    }
                });
                request = null;
                audio.sampleData(new ParsableByteArray(firstPacket), firstPacket.length);
                audio.sampleMetadata(firstTimeUs, C.BUFFER_FLAG_KEY_FRAME, firstPacket.length, 0, null);
                index = 1;
                return RESULT_CONTINUE;
            } catch (IOException unsupported) {
                // Only a positive non-AV3A classification selects another
                // extractor. Network, truncation and malformed AV3A errors
                // must preserve their original failure and retry semantics.
                if (!"no AV3A audio track".equals(unsupported.getMessage())) throw unsupported;
                closeNative();
                fallback = true;
                return selectDefault(input, seek);
            }
        }
        long[] range = nativeRange(handle, index);
        if (range.length == 0) return RESULT_END_OF_INPUT;
        if (position(input, range[0], seek)) return RESULT_SEEK;
        byte[] packet = read(input, range);
        long timeUs = nativeTime(handle, index, packet);
        audio.sampleData(new ParsableByteArray(packet), packet.length);
        audio.sampleMetadata(timeUs, C.BUFFER_FLAG_KEY_FRAME, packet.length, 0, null);
        index++;
        return RESULT_CONTINUE;
    }
    private int selectDefault(ExtractorInput input, PositionHolder seek) throws IOException {
        if (position(input, 0, seek)) return RESULT_SEEK;
        for (Extractor extractor : defaults) {
            boolean matches;
            try { matches = extractor.sniff(input); }
            catch (EOFException end) { matches = false; }
            finally { input.resetPeekPosition(); }
            if (matches) {
                delegate = extractor;
                delegate.init(output);
                return RESULT_CONTINUE;
            }
        }
        throw new IOException("Unsupported MP4 audio track");
    }
    private static boolean position(ExtractorInput input, long target, PositionHolder seek) throws IOException {
        long delta = target - input.getPosition();
        if (delta == 0) return false;
        if (delta > 0 && delta <= 65536) { input.skipFully((int)delta); return false; }
        seek.position = target;
        return true;
    }
    private static byte[] read(ExtractorInput input, long[] range) throws IOException {
        if (range.length != 2 || range[1] < 1 || range[1] > MAX_REQUEST)
            throw new IOException("Invalid AV3A read request");
        byte[] bytes = new byte[(int)range[1]];
        input.readFully(bytes, 0, bytes.length);
        return bytes;
    }
    @Override public void seek(long position, long timeUs) {
        if (delegate != null) delegate.seek(position, timeUs);
        else index = 0;
    }
    private void closeNative() {
        if (handle != 0) { nativeRelease(handle); handle = 0; }
        request = null;
    }
    @Override public void release() {
        closeNative();
        if (delegate != null) delegate.release();
    }
    private static native long nativeCreate(long length) throws IOException;
    private static native long[] nativeRequest(long handle) throws IOException;
    private static native void nativeAccept(long handle, byte[] bytes) throws IOException;
    private static native long[] nativeInfo(long handle) throws IOException;
    private static native long[] nativeRange(long handle, int index) throws IOException;
    private static native long nativeTime(long handle, int index, byte[] bytes) throws IOException;
    private static native int nativeChannelMask(byte[] packet) throws IOException;
    private static native void nativeRelease(long handle);
}
