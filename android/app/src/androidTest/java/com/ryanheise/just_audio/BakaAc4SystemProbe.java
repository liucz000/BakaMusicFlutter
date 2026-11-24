package com.ryanheise.just_audio;

import android.media.MediaCodec;
import android.media.MediaCodecInfo;
import android.media.MediaCodecList;
import android.media.MediaExtractor;
import android.media.MediaFormat;
import java.nio.ByteBuffer;
import org.json.JSONArray;
import org.json.JSONObject;

/** Read-only device probe. Run its dex with adb shell app_process; no app install. */
public final class BakaAc4SystemProbe {
    public static void main(String[] paths) throws Exception {
        JSONArray codecs = new JSONArray();
        for (MediaCodecInfo info : new MediaCodecList(MediaCodecList.ALL_CODECS).getCodecInfos()) {
            if (info.isEncoder() || info.isAlias()) continue;
            for (String type : info.getSupportedTypes()) {
                if (!"audio/ac4".equals(type)) continue;
                MediaCodecInfo.AudioCapabilities audio = info.getCapabilitiesForType(type).getAudioCapabilities();
                codecs.put(new JSONObject().put("name", info.getName())
                    .put("hardware", info.isHardwareAccelerated()).put("software", info.isSoftwareOnly())
                    .put("maxInputChannels", audio.getMaxInputChannelCount()));
            }
        }
        System.out.println("AC4_CODECS " + codecs);
        if (codecs.length() == 0) {
            // Vendor XML may name a component that is absent at runtime.
            // Attempt it explicitly, while retaining the empty enumeration.
            codecs.put(new JSONObject().put("name", "OMX.dolby.ac4.decoder"));
        }
        for (int file = 0; file < paths.length; file++) {
            for (int codec = 0; codec < codecs.length(); codec++) {
                for (long seekUs : new long[]{0, 120000000}) {
                    JSONObject result = new JSONObject().put("sample", file).put("seekUs", seekUs)
                        .put("decoder", codecs.getJSONObject(codec).getString("name"));
                    try { decode(paths[file], result); }
                    catch (Throwable error) { result.put("error", error.toString()); }
                    System.out.println("AC4_OUTPUT " + result);
                }
            }
        }
    }

    private static void decode(String path, JSONObject result) throws Exception {
        MediaExtractor extractor = new MediaExtractor();
        MediaCodec decoder = null;
        try {
            extractor.setDataSource(path);
            MediaFormat input = null;
            for (int i = 0; i < extractor.getTrackCount(); i++) {
                MediaFormat candidate = extractor.getTrackFormat(i);
                if ("audio/ac4".equals(candidate.getString(MediaFormat.KEY_MIME))) {
                    input = candidate; extractor.selectTrack(i); break;
                }
            }
            if (input == null) throw new IllegalArgumentException("No AC-4 audio track");
            result.put("inputChannels", input.getInteger(MediaFormat.KEY_CHANNEL_COUNT))
                .put("inputRate", input.getInteger(MediaFormat.KEY_SAMPLE_RATE));
            extractor.seekTo(result.getLong("seekUs"), MediaExtractor.SEEK_TO_PREVIOUS_SYNC);
            decoder = MediaCodec.createByCodecName(result.getString("decoder"));
            decoder.configure(input, null, null, 0);
            decoder.start();
            MediaCodec.BufferInfo buffer = new MediaCodec.BufferInfo();
            boolean inputEnded = false;
            long bytes = 0, firstUs = -1, lastUs = -1;
            int buffers = 0;
            long deadline = System.nanoTime() + 20000000000L;
            while (System.nanoTime() < deadline) {
                if (!inputEnded) {
                    int slot = decoder.dequeueInputBuffer(10000);
                    if (slot >= 0) {
                        ByteBuffer data = decoder.getInputBuffer(slot);
                        int size = extractor.readSampleData(data, 0);
                        if (size < 0) {
                            decoder.queueInputBuffer(slot, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM);
                            inputEnded = true;
                        } else {
                            decoder.queueInputBuffer(slot, 0, size, extractor.getSampleTime(), 0);
                            extractor.advance();
                        }
                    }
                }
                int slot = decoder.dequeueOutputBuffer(buffer, 10000);
                if (slot == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    MediaFormat output = decoder.getOutputFormat();
                    result.put("outputFormat", output.toString());
                    for (String key : new String[]{MediaFormat.KEY_CHANNEL_COUNT, MediaFormat.KEY_SAMPLE_RATE,
                            MediaFormat.KEY_CHANNEL_MASK, MediaFormat.KEY_PCM_ENCODING}) {
                        if (output.containsKey(key)) result.put(key, output.getInteger(key));
                    }
                } else if (slot >= 0) {
                    if (buffer.size > 0) {
                        bytes += buffer.size; buffers++;
                        if (firstUs < 0) firstUs = buffer.presentationTimeUs;
                        lastUs = buffer.presentationTimeUs;
                    }
                    boolean ended = (buffer.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0;
                    decoder.releaseOutputBuffer(slot, false);
                    if (ended || lastUs - firstUs >= 3000000) break;
                }
            }
            result.put("pcmBytes", bytes).put("pcmBuffers", buffers)
                .put("firstPtsUs", firstUs).put("lastPtsUs", lastUs);
            if (bytes == 0) throw new IllegalStateException("No PCM within deadline");
        } finally {
            if (decoder != null) decoder.release();
            extractor.release();
        }
    }
}
