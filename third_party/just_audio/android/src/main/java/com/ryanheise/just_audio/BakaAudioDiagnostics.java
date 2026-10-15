package com.ryanheise.just_audio;

import android.content.Context;
import android.media.AudioManager;
import android.media.AudioDeviceInfo;
import android.os.Build;
import android.os.SystemClock;
import androidx.media3.common.Format;
import androidx.media3.common.C;
import androidx.media3.exoplayer.ExoPlayer;
import androidx.media3.exoplayer.DecoderReuseEvaluation;
import androidx.media3.exoplayer.analytics.AnalyticsListener;
import androidx.media3.exoplayer.audio.AudioSink;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.Map;

/** Renderer observations only: AudioTrack configuration is not speaker proof. */
final class BakaAudioDiagnostics implements AnalyticsListener {
    private long epoch;
    private String decoder;
    private AudioSink.AudioTrackConfig track;
    private boolean advancing;

    void reset() {
        epoch = SystemClock.elapsedRealtime();
        advancing = false;
    }
    @Override public void onAudioDecoderInitialized(EventTime time, String name, long initialized, long duration) {
        if (time.realtimeMs >= epoch) decoder = name;
    }
    @Override public void onAudioDecoderReleased(EventTime time, String name) {
        if (name.equals(decoder)) decoder = null;
    }
    @Override public void onAudioTrackInitialized(EventTime time, AudioSink.AudioTrackConfig config) {
        if (time.realtimeMs >= epoch) { track = config; advancing = false; }
    }
    @Override public void onAudioTrackReleased(EventTime time, AudioSink.AudioTrackConfig config) {
        // Identity protects a newly initialized track from a delayed old release.
        if (track == config) { track = null; advancing = false; }
    }
    @Override public void onAudioPositionAdvancing(EventTime time, long startTimeMs) {
        if (time.realtimeMs >= epoch) advancing = true;
    }
    Map<String, Object> snapshot(Context context, ExoPlayer player) {
        Map<String, Object> result = new HashMap<>();
        result.put("decoder", decoder);
        result.put("trackInitialized", track != null);
        result.put("positionAdvancingObserved", advancing);
        result.put("spatialOutputVerified", false);
        if (player != null) {
            Format format = player.getAudioFormat();
            if (format != null) {
                result.put("inputMime", format.sampleMimeType);
                result.put("inputChannels", format.channelCount);
                result.put("inputSampleRate", format.sampleRate);
                int bits = switch (format.pcmEncoding) {
                    case C.ENCODING_PCM_8BIT -> 8;
                    case C.ENCODING_PCM_16BIT -> 16;
                    case C.ENCODING_PCM_24BIT -> 24;
                    case C.ENCODING_PCM_32BIT, C.ENCODING_PCM_FLOAT -> 32;
                    default -> 0;
                };
                if (bits > 0) result.put("inputBits", bits);
            }
            result.put("playing", player.isPlaying());
        }
        if (track != null) {
            result.put("sinkChannels", Integer.bitCount(track.channelConfig));
            result.put("sinkChannelMask", track.channelConfig);
            result.put("sinkSampleRate", track.sampleRate);
            result.put("sinkEncoding", track.encoding);
            result.put("offload", track.offload);
        }
        AudioManager manager = (AudioManager) context.getSystemService(Context.AUDIO_SERVICE);
        if (manager != null && Build.VERSION.SDK_INT >= 23) {
            // Available devices, NOT this AudioTrack's actual route.
            ArrayList<Integer> types = new ArrayList<>();
            for (AudioDeviceInfo device : manager.getDevices(AudioManager.GET_DEVICES_OUTPUTS)) types.add(device.getType());
            result.put("availableOutputTypes", types);
        }
        if (manager != null && Build.VERSION.SDK_INT >= 32) {
            try {
                result.put("spatializerAvailable", manager.getSpatializer().isAvailable());
                result.put("spatializerEnabled", manager.getSpatializer().isEnabled());
            } catch (RuntimeException ignored) { /* Unsupported vendor implementation: unknown. */ }
        }
        return result;
    }
}
