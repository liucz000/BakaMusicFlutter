package com.ryanheise.just_audio;

import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.common.MimeTypes;
import androidx.media3.common.PlaybackException;
import androidx.media3.common.TrackGroup;
import androidx.media3.common.Tracks;
import androidx.media3.exoplayer.ExoPlayer;
import com.google.common.collect.ImmutableList;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel.Result;
import java.lang.reflect.Field;
import java.lang.reflect.Proxy;
import java.util.Collections;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;
import static org.junit.Assert.*;

@RunWith(RobolectricTestRunner.class)
@Config(manifest = Config.NONE, sdk = 35)
public class BakaEac3TrackSelectionTest {
    private static Tracks.Group group(String mime, int support, boolean selected) {
        return new Tracks.Group(new TrackGroup(new Format.Builder()
            .setSampleMimeType(mime).setSampleRate(48000).setChannelCount(2).build()),
            false, new int[]{support}, new boolean[]{selected});
    }

    private static final class Preparation implements Result {
        String error;
        boolean success;
        public void success(Object value) { success = true; }
        public void error(String code, String message, Object details) { error = code; }
        public void notImplemented() { fail("unexpected method result"); }
    }

    private static void set(AudioPlayer player, String name, Object value) throws Exception {
        Field field = AudioPlayer.class.getDeclaredField(name);
        field.setAccessible(true);
        field.set(player, value);
    }

    private void check(Tracks tracks, boolean unsupported) throws Exception {
        int[] stops = {0};
        BinaryMessenger messenger = (BinaryMessenger) Proxy.newProxyInstance(
            getClass().getClassLoader(), new Class<?>[]{BinaryMessenger.class},
            (proxy, method, args) -> null);
        AudioPlayer bridge = new AudioPlayer(RuntimeEnvironment.getApplication(), messenger,
            "eac3-test", null, Collections.emptyList(), null, false, true);
        ExoPlayer engine = (ExoPlayer) Proxy.newProxyInstance(getClass().getClassLoader(),
            new Class<?>[]{ExoPlayer.class}, (proxy, method, args) -> {
                if (method.getName().equals("stop")) stops[0]++;
                if (method.getReturnType() == long.class) return 0L;
                if (method.getReturnType() == int.class) return 0;
                if (method.getReturnType() == boolean.class) return false;
                return null;
            });
        Preparation result = new Preparation();
        set(bridge, "player", engine);
        set(bridge, "prepareResult", result);
        set(bridge, "processingState", AudioPlayer.ProcessingState.loading);
        bridge.onTracksChanged(tracks);
        assertEquals(unsupported ? 1 : 0, stops[0]);
        assertEquals(unsupported ? String.valueOf(
            PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED) : null, result.error);
        assertFalse(result.success);
    }

    @Test public void unsupportedEac3FailsPreparationInsteadOfRunningSilentClock() throws Exception {
        for (String mime : new String[]{MimeTypes.AUDIO_E_AC3, MimeTypes.AUDIO_E_AC3_JOC}) {
            for (int support : new int[]{C.FORMAT_UNSUPPORTED_TYPE, C.FORMAT_UNSUPPORTED_SUBTYPE}) {
                check(new Tracks(ImmutableList.of(group(mime, support, false))), true);
            }
        }
    }

    @Test public void emptyDiscoveryAndSupportedTracksDoNotTriggerFallback() throws Exception {
        check(Tracks.EMPTY, false);
        check(new Tracks(ImmutableList.of(group(MimeTypes.AUDIO_E_AC3, C.FORMAT_HANDLED, true))), false);
        check(new Tracks(ImmutableList.of(group(MimeTypes.AUDIO_E_AC3,
            C.FORMAT_EXCEEDS_CAPABILITIES, true))), false);
        check(new Tracks(ImmutableList.of(group(MimeTypes.AUDIO_E_AC3, C.FORMAT_HANDLED, false))), false);
        check(new Tracks(ImmutableList.of(group(MimeTypes.AUDIO_E_AC3, C.FORMAT_UNSUPPORTED_DRM, false))), false);
        check(new Tracks(ImmutableList.of(group(MimeTypes.AUDIO_AAC, C.FORMAT_UNSUPPORTED_TYPE, false))), false);
    }

    @Test public void selectedAlternativeAudioPreventsEac3FailureRegardlessOfGroupOrder() throws Exception {
        Tracks.Group unsupported = group(MimeTypes.AUDIO_E_AC3, C.FORMAT_UNSUPPORTED_TYPE, false);
        Tracks.Group selected = group(MimeTypes.AUDIO_AAC, C.FORMAT_HANDLED, true);
        check(new Tracks(ImmutableList.of(unsupported, selected)), false);
        check(new Tracks(ImmutableList.of(selected, unsupported)), false);
    }
}
