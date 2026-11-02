package com.ryanheise.audioservice;

import android.app.PendingIntent;
import android.content.Intent;
import android.os.Bundle;
import android.support.v4.media.MediaMetadataCompat;
import android.support.v4.media.RatingCompat;
import android.support.v4.media.session.PlaybackStateCompat;
import android.view.KeyEvent;

import java.lang.reflect.Proxy;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.Robolectric;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.Shadows;
import org.robolectric.annotation.Config;

import static org.junit.Assert.*;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = 36, manifest = Config.NONE)
@SuppressWarnings("deprecation")
public class MediaNotificationTransportTest {
    private AudioService service;
    private AudioService.MediaSessionCallback callback;
    private final List<String> commands = new ArrayList<>();

    @Before
    public void setUp() {
        service = Robolectric.buildService(AudioService.class).get();
        callback = service.new MediaSessionCallback();
        AudioService.init((AudioService.ServiceListener) Proxy.newProxyInstance(
            AudioService.ServiceListener.class.getClassLoader(),
            new Class<?>[] { AudioService.ServiceListener.class },
            (proxy, method, arguments) -> {
                commands.add(method.getName() + (arguments == null ? "" : Arrays.toString(arguments)));
                return null;
            }));
    }

    @After
    public void tearDown() {
        AudioService.init(null);
    }

    private Intent notificationIntent(long action) {
        PendingIntent pending = service.buildMediaButtonPendingIntent(action);
        assertNotNull(pending);
        return Shadows.shadowOf(pending).getSavedIntent();
    }

    private void dispatchNotification(long action) throws Exception {
        Intent intent = notificationIntent(action);
        KeyEvent event = intent.getParcelableExtra(Intent.EXTRA_KEY_EVENT, KeyEvent.class);
        assertNotNull(event);
        boolean accepted = (Boolean) KeyEvent.class
            .getDeclaredMethod("isMediaSessionKey", int.class)
            .invoke(null, event.getKeyCode());
        assertTrue("Framework rejects notification key " + event.getKeyCode(), accepted);
        assertTrue(callback.onMediaButtonEvent(intent));
    }

    @Test
    public void heartRatingMetadataAndBothCallbackFormsAreAvailable() {
        for (boolean favorite : new boolean[] { false, true }) {
            RatingCompat rating = RatingCompat.newHeartRating(favorite);
            MediaMetadataCompat metadata = service.createMediaMetadata(
                "song", "Song", null, null, null, null, null, true,
                null, null, null, rating, null);
            assertEquals(favorite, metadata.getRating(
                MediaMetadataCompat.METADATA_KEY_USER_RATING).hasHeart());
            callback.onSetRating(rating);
            callback.onSetRating(rating, new Bundle());
        }
        assertEquals(4, commands.size());
        for (String command : commands) assertTrue(command.startsWith("onSetRating["));
    }

    @Test
    public void pauseThenResumeUsesAcceptedExplicitCommandsRepeatedly() throws Exception {
        for (int cycle = 0; cycle < 3; cycle++) {
            dispatchNotification(PlaybackStateCompat.ACTION_PAUSE);
            dispatchNotification(PlaybackStateCompat.ACTION_PLAY);
        }
        assertEquals(Arrays.asList("onPause", "onPlay", "onPause", "onPlay", "onPause", "onPlay"), commands);
    }

    @Test
    public void repeatedPlayAndPauseAreNotHeadsetToggles() throws Exception {
        dispatchNotification(PlaybackStateCompat.ACTION_PLAY);
        dispatchNotification(PlaybackStateCompat.ACTION_PLAY);
        dispatchNotification(PlaybackStateCompat.ACTION_PAUSE);
        dispatchNotification(PlaybackStateCompat.ACTION_PAUSE);
        assertEquals(Arrays.asList("onPlay", "onPlay", "onPause", "onPause"), commands);
    }

    @Test
    public void playAndPausePendingIntentsAreDistinct() {
        assertNotEquals(service.buildMediaButtonPendingIntent(PlaybackStateCompat.ACTION_PLAY),
            service.buildMediaButtonPendingIntent(PlaybackStateCompat.ACTION_PAUSE));
        assertEquals(KeyEvent.KEYCODE_MEDIA_PLAY, AudioService.toKeyCode(PlaybackStateCompat.ACTION_PLAY));
        assertEquals(KeyEvent.KEYCODE_MEDIA_PAUSE, AudioService.toKeyCode(PlaybackStateCompat.ACTION_PAUSE));
    }

    @Test
    public void skipAndStopKeepTheirExistingCallbacks() throws Exception {
        dispatchNotification(PlaybackStateCompat.ACTION_SKIP_TO_PREVIOUS);
        dispatchNotification(PlaybackStateCompat.ACTION_SKIP_TO_NEXT);
        dispatchNotification(PlaybackStateCompat.ACTION_STOP);
        assertEquals(Arrays.asList("onClick[previous]", "onClick[next]", "onStop"), commands);
    }

    @Test
    public void headsetToggleStillUsesClickAndKeyUpIsIgnored() {
        for (int keyCode : new int[] { KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, KeyEvent.KEYCODE_HEADSETHOOK }) {
            callback.onMediaButtonEvent(new Intent(Intent.ACTION_MEDIA_BUTTON)
                .putExtra(Intent.EXTRA_KEY_EVENT, new KeyEvent(KeyEvent.ACTION_DOWN, keyCode)));
            callback.onMediaButtonEvent(new Intent(Intent.ACTION_MEDIA_BUTTON)
                .putExtra(Intent.EXTRA_KEY_EVENT, new KeyEvent(KeyEvent.ACTION_UP, keyCode)));
        }
        assertEquals(Arrays.asList("onClick[media]", "onClick[media]"), commands);
    }

    @Test
    public void legacyInFlightAliasesStillHaveExplicitCallbacks() {
        for (int keyCode : new int[] { AudioService.KEYCODE_BYPASS_PAUSE, AudioService.KEYCODE_BYPASS_PLAY }) {
            callback.onMediaButtonEvent(new Intent(Intent.ACTION_MEDIA_BUTTON)
                .putExtra(Intent.EXTRA_KEY_EVENT, new KeyEvent(KeyEvent.ACTION_DOWN, keyCode)));
        }
        assertEquals(Arrays.asList("onPause", "onPlay"), commands);
    }
}
