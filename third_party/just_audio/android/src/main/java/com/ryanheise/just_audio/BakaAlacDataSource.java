package com.ryanheise.just_audio;

import android.content.Context;
import android.content.res.AssetFileDescriptor;
import android.net.Uri;
import androidx.media3.common.C;
import androidx.media3.datasource.DataSource;
import androidx.media3.datasource.DataSpec;
import androidx.media3.datasource.TransferListener;
import java.io.IOException;
import java.util.Map;
import java.util.List;

/** Original local file -> bounded Rust ALAC/large-frame FLAC decoding -> virtual WAV for Media3.
 * Other codecs and remote sources retain the existing DataSource. No music copy.
 */
final class BakaAlacDataSource implements DataSource {
    static { System.loadLibrary("baka_ffi"); }
    private final Context context;
    private final DataSource fallback;
    private long handle, position, remaining;
    private boolean delegated, opened;
    private DataSpec spec;
    private final java.util.ArrayList<TransferListener> listeners = new java.util.ArrayList<>();
    private Uri uri;

    BakaAlacDataSource(Context context, DataSource fallback) {
        this.context = context.getApplicationContext();
        this.fallback = fallback;
    }
    @Override public void addTransferListener(TransferListener listener) {
        if (!listeners.contains(listener)) listeners.add(listener);
        fallback.addTransferListener(listener);
    }
    @Override public long open(DataSpec spec) throws IOException {
        this.spec = spec;
        uri = spec.uri;
        String scheme = uri.getScheme();
        // Do not run file probing or decoding for HTTP/online source URLs.
        if ("file".equals(scheme) || "content".equals(scheme)) {
            try (AssetFileDescriptor asset = context.getContentResolver().openAssetFileDescriptor(uri, "r")) {
                if (asset == null) throw new IOException("Original audio source is unavailable");
                handle = nativeOpen(asset.getParcelFileDescriptor().getFd(), asset.getStartOffset(), asset.getDeclaredLength());
            } catch (IOException | RuntimeException error) {
                if (handle != 0) { nativeClose(handle); handle = 0; }
                throw error;
            }
        }
        if (handle == 0) {
            delegated = true;
            return fallback.open(spec);
        }
        try {
            for (TransferListener listener : listeners) listener.onTransferInitializing(this, spec, false);
            long total = nativeLength(handle);
            if (spec.position > total) throw new IOException("PCM read position exceeds length");
            position = spec.position;
            remaining = total - position;
            if (spec.length != C.LENGTH_UNSET) remaining = Math.min(remaining, spec.length);
            opened = true;
            for (TransferListener listener : listeners) listener.onTransferStart(this, spec, false);
            return remaining;
        } catch (IOException | RuntimeException error) {
            nativeClose(handle); handle = 0;
            throw error;
        }
    }
    @Override public int read(byte[] buffer, int offset, int length) throws IOException {
        if (delegated) return fallback.read(buffer, offset, length);
        if (length == 0) return 0;
        if (remaining == 0) return C.RESULT_END_OF_INPUT;
        int count = nativeRead(handle, position, buffer, offset, (int)Math.min(remaining, length));
        if (count <= 0) throw new IOException("Unexpected end of local audio");
        position += count; remaining -= count;
        for (TransferListener listener : listeners) listener.onBytesTransferred(this, spec, false, count);
        return count;
    }
    @Override public Uri getUri() { return delegated ? fallback.getUri() : uri; }
    @Override public Map<String,List<String>> getResponseHeaders() { return delegated ? fallback.getResponseHeaders() : java.util.Collections.emptyMap(); }
    @Override public void close() throws IOException {
        try {
            if (delegated) fallback.close();
            else if (handle != 0) nativeClose(handle);
        } finally {
            handle = 0; delegated = false; uri = null;
            if (opened) { opened = false;
                for (TransferListener listener : listeners) listener.onTransferEnd(this, spec, false);
            }
            spec = null;
        }
    }
    private static native long nativeOpen(int fd, long offset, long length) throws IOException;
    private static native long nativeLength(long handle) throws IOException;
    private static native int nativeRead(long handle, long position, byte[] output, int offset, int length) throws IOException;
    private static native void nativeClose(long handle);
}
