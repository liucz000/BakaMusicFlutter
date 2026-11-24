package com.ryanheise.just_audio;

import android.media.AudioAttributes;
import android.media.AudioFormat;
import android.media.AudioTrack;
import android.media.MediaExtractor;
import android.media.MediaFormat;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Arrays;
import org.json.JSONObject;

/** Standalone JNI contract probe; never compiled into the app or its test APK. */
public final class BakaAc4Decoder {
    private static native long nativeCreate();
    private static native long nativeDecode(long handle, ByteBuffer input, int offset, int length, ByteBuffer output, boolean reset);
    private static native int nativeChannelMask(long handle);
    private static native void nativeRelease(long handle);

    public static void main(String[] args) throws Exception {
        System.load(args[0]);
        for (int sample = 1; sample < args.length; sample++) {
            JSONObject result = new JSONObject().put("sample", sample - 1);
            try { decode(args[sample], result); }
            catch (Throwable error) { result.put("error", error.toString()); }
            System.out.println("AC4_NATIVE " + result);
        }
        // AudioTrack creates framework event threads in app_process. This is a
        // disposable probe VM, so do not wait for those non-daemon threads.
        System.exit(0);
    }

    private static void decode(String path, JSONObject result) throws Exception {
        MediaExtractor extractor = new MediaExtractor();
        long handle = nativeCreate();
        if (handle == 0) throw new IllegalStateException("No native decoder");
        try {
            extractor.setDataSource(path);
            for (int track = 0; track < extractor.getTrackCount(); track++) {
                MediaFormat format = extractor.getTrackFormat(track);
                if ("audio/ac4".equals(format.getString(MediaFormat.KEY_MIME))) {
                    extractor.selectTrack(track);
                    result.put("inputSignals", format.getInteger(MediaFormat.KEY_CHANNEL_COUNT));
                    break;
                }
            }
            ByteBuffer input = ByteBuffer.allocateDirect(1024 * 1024);
            ByteBuffer pcm = ByteBuffer.allocateDirect(2048 * 12 * 4).order(ByteOrder.LITTLE_ENDIAN);
            byte[] first = null;
            byte[] firstPacket = null;
            double[] energy = new double[12];
            int channels = 0, rate = 0, frames = 0, mask = 0;
            for (int packet = 0; packet < 48; packet++) {
                input.clear(); pcm.clear();
                int size = extractor.readSampleData(input, 0);
                if (size < 0) break;
                if (firstPacket == null) {
                    firstPacket = new byte[size];
                    input.position(0); input.get(firstPacket); input.position(0);
                }
                long output = nativeDecode(handle, input, 0, size, pcm, packet == 0);
                int count = (int)(output & 0xffffffL);
                if (count == 0) throw new IllegalStateException("Missing PCM");
                rate = (int)(output >>> 32); channels = (int)((output >>> 24) & 255);
                mask = nativeChannelMask(handle);
                if (Integer.bitCount(mask) != channels || count % (channels * 4) != 0)
                    throw new IllegalStateException("Invalid PCM layout");
                frames += count / (channels * 4);
                for (int offset = 0; offset < count; offset += 4) {
                    float value = pcm.getFloat(offset);
                    if (!Float.isFinite(value)) throw new IllegalStateException("Nonfinite PCM");
                    energy[(offset / 4) % channels] += (double)value * value;
                }
                if (first == null) { first = new byte[count]; pcm.position(0); pcm.get(first); }
                extractor.advance();
            }
            result.put("rate", rate).put("channels", channels).put("androidMask", mask)
                .put("frames", frames).put("energy", new org.json.JSONArray(energy));
            extractor.seekTo(0, MediaExtractor.SEEK_TO_PREVIOUS_SYNC);
            input.clear(); pcm.clear();
            int size = extractor.readSampleData(input, 0);
            byte[] seekPacket = new byte[size]; input.position(0); input.get(seekPacket);
            result.put("seekReturnsFirstPacket", Arrays.equals(firstPacket, seekPacket))
                .put("seekSampleTimeUs", extractor.getSampleTime());
            // Compare identical compressed packets: extractor seek selection
            // and decoder history reset are independent behaviors.
            input.clear(); input.put(firstPacket);
            long reset = nativeDecode(handle, input, 0, firstPacket.length, pcm, true);
            byte[] repeated = new byte[(int)(reset & 0xffffffL)]; pcm.position(0); pcm.get(repeated);
            if (!Arrays.equals(first, repeated)) throw new IllegalStateException("Reset differs");
            result.put("resetMatches", true);
            if (result.getInt("inputSignals") > 12) {
                if (channels != 12 || mask != (0x2d63f << 2)) throw new IllegalStateException("Not 7.1.4");
                for (int ch = 8; ch < 12; ch++) if (energy[ch] <= 0) throw new IllegalStateException("Missing height feed");
            }
            probeSink(rate, channels, mask, result);
        } finally {
            nativeRelease(handle); extractor.release();
        }
    }

    private static void probeSink(int rate, int channels, int mask, JSONObject result) throws Exception {
        AudioTrack track = null;
        try {
            int min = AudioTrack.getMinBufferSize(rate, mask, AudioFormat.ENCODING_PCM_FLOAT);
            result.put("audioTrackMinBytes", min);
            if (min <= 0) return;
            track = new AudioTrack.Builder().setAudioAttributes(new AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build())
                .setAudioFormat(new AudioFormat.Builder().setSampleRate(rate).setChannelMask(mask)
                    .setEncoding(AudioFormat.ENCODING_PCM_FLOAT).build())
                .setBufferSizeInBytes(Math.max(min, 4800 * channels * 4)).setTransferMode(AudioTrack.MODE_STREAM).build();
            track.play();
            // Zero-valued PCM tests route acceptance without playing the recording.
            // Some routes enlarge the requested buffer/start threshold. Fill
            // the actual buffer so a short diagnostic write can start playback.
            int frames = Math.max(4800, track.getBufferSizeInFrames());
            if (frames > rate * 2) throw new IllegalStateException("Unbounded AudioTrack buffer");
            int samples = frames * channels;
            result.put("audioTrackBufferFrames", frames);
            int written = track.write(new float[samples], 0, samples, AudioTrack.WRITE_BLOCKING);
            long deadline = System.nanoTime() + 2000000000L;
            while (track.getPlaybackHeadPosition() == 0 && System.nanoTime() < deadline) Thread.sleep(20);
            result.put("audioTrackState", track.getState()).put("audioTrackInputChannels", track.getChannelCount())
                .put("zeroSamplesWritten", written).put("playbackHeadFrames", track.getPlaybackHeadPosition());
            if (track.getRoutedDevice() != null) result.put("routedDeviceType", track.getRoutedDevice().getType());
        } catch (Throwable error) { result.put("audioTrackError", error.toString()); }
        finally { if (track != null) track.release(); }
    }
}
