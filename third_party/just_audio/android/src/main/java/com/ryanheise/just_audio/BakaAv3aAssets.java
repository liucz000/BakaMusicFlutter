package com.ryanheise.just_audio;

import android.content.Context;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;

/** Immutable APK assets, read lazily only when an AV3A decoder is selected. */
final class BakaAv3aAssets {
    private static byte[][] cached;
    static synchronized byte[][] load(Context context) throws IOException {
        if (cached == null) {
            byte[] model = read(context, "av3a/model.bin", 32 * 1024 * 1024);
            byte[] lsf = read(context, "av3a/lsf.bin", 43976);
            if (lsf.length != 43976) throw new IOException("Invalid AV3A LSF asset size");
            cached = new byte[][] {model, lsf};
        }
        return cached;
    }
    private static byte[] read(Context context, String name, int limit) throws IOException {
        try (InputStream input = context.getAssets().open(name);
             ByteArrayOutputStream output = new ByteArrayOutputStream()) {
            byte[] block = new byte[8192];
            int count;
            while ((count = input.read(block)) != -1) {
                if (count > limit - output.size()) throw new IOException("AV3A asset size limit");
                output.write(block, 0, count);
            }
            if (output.size() == 0) throw new IOException("Empty AV3A asset");
            return output.toByteArray();
        }
    }
}
