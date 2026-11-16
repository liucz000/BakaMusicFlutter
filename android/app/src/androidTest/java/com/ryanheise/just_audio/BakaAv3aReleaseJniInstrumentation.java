package com.ryanheise.just_audio;

import android.app.Activity;
import android.app.Instrumentation;
import android.os.Bundle;
import java.io.DataInputStream;
import java.lang.reflect.Method;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Arrays;

/** Reflection uses only names covered by the app's JNI keep rules. */
public final class BakaAv3aReleaseJniInstrumentation extends Instrumentation {
    @Override public void onCreate(Bundle arguments) { super.onCreate(arguments); start(); }
    private static Method method(Class<?> type, String name, Class<?>... parameters) throws Exception {
        Method method = type.getDeclaredMethod(name, parameters);
        method.setAccessible(true);
        return method;
    }
    @Override public void onStart() {
        Bundle result = new Bundle();
        long handle = 0;
        Method release = null;
        try {
            System.loadLibrary("baka_ffi");
            Class<?> decoder = Class.forName("com.ryanheise.just_audio.BakaAv3aDecoder");
            Class<?> extractor = Class.forName("com.ryanheise.just_audio.BakaAv3aExtractor");
            Method create = method(decoder, "nativeCreate", byte[].class, byte[].class);
            Method decode = method(decoder, "nativeDecode", long.class, ByteBuffer.class, int.class, int.class, ByteBuffer.class, boolean.class);
            Method mask = method(extractor, "nativeChannelMask", byte[].class);
            release = method(decoder, "nativeRelease", long.class);
            byte[] model, lsf, expected;
            try (var input = getTargetContext().getAssets().open("av3a/model.bin")) { model = input.readAllBytes(); }
            try (var input = getTargetContext().getAssets().open("av3a/lsf.bin")) { lsf = input.readAllBytes(); }
            try (var input = getContext().getAssets().open("av3a/pcm.bin")) { expected = input.readAllBytes(); }
            handle = (long)create.invoke(null, model, lsf);
            if (handle == 0) throw new AssertionError("JNI handle missing");
            ByteBuffer reference = ByteBuffer.wrap(expected).order(ByteOrder.LITTLE_ENDIAN);
            ByteBuffer output = ByteBuffer.allocateDirect(1024 * 16 * 4).order(ByteOrder.LITTLE_ENDIAN);
            byte[] first = null, firstPcm = null;
            int frames = 0;
            try (var input = new DataInputStream(getContext().getAssets().open("av3a/packets.bin"))) {
                while (input.available() > 0) {
                    int length = input.readInt();
                    if (length < 1 || length > 1024 * 1024) throw new AssertionError("Fixture size");
                    byte[] packet = new byte[length]; input.readFully(packet);
                    ByteBuffer compressed = ByteBuffer.allocateDirect(length + 3);
                    compressed.position(3); compressed.put(packet);
                    output.clear();
                    long decoded = (long)decode.invoke(null, handle, compressed, 3, length, output, false);
                    int bytes = (int)(decoded & 0x00ffffffL);
                    if ((decoded >>> 32) != 48000 || ((decoded >>> 24) & 255) != 12 || bytes != 49152)
                        throw new AssertionError("JNI output layout");
                    output.position(0); output.limit(bytes);
                    if (frames == 0) {
                        first = packet; firstPcm = new byte[bytes]; output.duplicate().get(firstPcm);
                        if ((int)mask.invoke(null, (Object)packet) != 0xb58fc) throw new AssertionError("JNI channel mask");
                    }
                    while (output.hasRemaining()) {
                        float value = output.getFloat();
                        int s16 = (int)Math.max(-32768, Math.min(32767, Math.floor(value * 32768.0f + 0.5f)));
                        if (!reference.hasRemaining() || s16 != reference.getShort()) throw new AssertionError("JNI PCM mismatch");
                    }
                    frames++;
                }
            }
            if (frames != 8 || reference.hasRemaining()) throw new AssertionError("JNI frame count");
            ByteBuffer compressed = ByteBuffer.allocateDirect(first.length); compressed.put(first);
            output.clear(); decode.invoke(null, handle, compressed, 0, first.length, output, true);
            byte[] reset = new byte[firstPcm.length]; output.position(0); output.get(reset);
            if (!Arrays.equals(firstPcm, reset)) throw new AssertionError("JNI reset mismatch");
            result.putInt("nativeFrames", frames);
            result.putBoolean("pcmExactAfterAndroidMapping", true);
            result.putBoolean("r8JniNamesCallable", true);
            result.putString("result", "passed");
        } catch (Throwable error) {
            result.putString("failure", error.toString());
        } finally {
            if (handle != 0 && release != null) try { release.invoke(null, handle); } catch (Exception ignored) { }
        }
        finish(result.containsKey("failure") ? Activity.RESULT_CANCELED : Activity.RESULT_OK, result);
    }
}
