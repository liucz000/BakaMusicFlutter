package com.ryanheise.audioservice;

import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.os.Bundle;
import android.os.SystemClock;
import android.support.v4.media.MediaMetadataCompat;
import android.support.v4.media.RatingCompat;
import android.support.v4.media.session.PlaybackStateCompat;
import androidx.media3.common.Player;
import androidx.media3.common.HeartRating;
import androidx.media3.session.MediaLibraryService;
import androidx.media3.session.MediaSession;
import androidx.media3.session.SessionCommand;
import androidx.media3.session.SessionResult;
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
import org.robolectric.android.controller.ServiceController;
import static org.junit.Assert.*;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = 36, manifest = Config.NONE, shadows = Media3SessionTest.RecordingMediaSession.class)
@SuppressWarnings("deprecation")
public class Media3SessionTest {
    @org.robolectric.annotation.Implements(android.media.session.MediaSession.class)
    public static class RecordingMediaSession extends org.robolectric.shadows.ShadowMediaSession {
        static final List<Bundle> extrasWrites = new ArrayList<>();
        // Robolectric's MediaController shadow doesn't deliver system callbacks.
        // Observe the real Media3 -> legacy -> framework write instead.
        @org.robolectric.annotation.Implementation
        protected void setExtras(Bundle extras) { extrasWrites.add(new Bundle(extras)); }
    }
    public static class TestService extends AudioService {
        boolean useArtworkFixture;
        Bitmap artworkFixture;
        @Override protected void initializeFlutterEngine() {}
        @Override int getResourceId(String name) { return android.R.drawable.ic_media_play; }
        @Override Bitmap loadArtBitmap(String uri, String thumbnail) {
            return useArtworkFixture ? artworkFixture : super.loadArtBitmap(uri, thumbnail);
        }
    }
    private ServiceController<TestService> lifecycle;
    private TestService service;
    private MediaLibraryService.MediaLibrarySession session;
    private final List<String> calls = new ArrayList<>();
    @Before public void setUp() {
        RecordingMediaSession.extrasWrites.clear();
        lifecycle = Robolectric.buildService(TestService.class).create();
        service = lifecycle.get();
        session = service.onGetSession(null);
        AudioService.init((AudioService.ServiceListener) Proxy.newProxyInstance(
                AudioService.ServiceListener.class.getClassLoader(),
                new Class<?>[] { AudioService.ServiceListener.class }, (proxy, method, args) -> {
                    calls.add(method.getName() + (args == null ? "" : Arrays.toString(args)));
                    return null;
                }));
        service.setMetadata(service.createMediaMetadata("song", "Song", null, "Singer", null,
                120000L, null, true, null, null, null, RatingCompat.newHeartRating(false), null));
        publish(true);
    }
    private void publish(boolean playing) {
        service.setState(Arrays.asList(new MediaControl("drawable/icon", "Favorite", 0,
                new CustomMediaAction("toggleFavorite", null))),
                PlaybackStateCompat.ACTION_SEEK_TO | PlaybackStateCompat.ACTION_SKIP_TO_NEXT
                | PlaybackStateCompat.ACTION_SKIP_TO_PREVIOUS, new int[] {},
                AudioProcessingState.ready, playing, 1000, 5000, 1, SystemClock.elapsedRealtime(),
                null, null, 0, 0, false, null);
    }
    @After public void tearDown() {
        AudioService.init(null);
        lifecycle.destroy();
    }
    @Test public void servicePublishesOnlyMedia3SessionAndForwardsTransport() {
        assertTrue(service instanceof MediaLibraryService);
        assertEquals("song", session.getPlayer().getCurrentMediaItem().mediaId);
        assertEquals(120000, session.getPlayer().getDuration());
        assertEquals(Player.STATE_READY, session.getPlayer().getPlaybackState());
        session.getPlayer().pause();
        session.getPlayer().play();
        session.getPlayer().seekTo(2300);
        session.getPlayer().seekToNextMediaItem();
        session.getPlayer().seekToPreviousMediaItem();
        assertEquals(Arrays.asList("onPause", "onPlay", "onSeekTo[2300]", "onSkipToNext", "onSkipToPrevious"), calls);
    }

    @Test
    @org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
    public void privateArtworkPublishesBoundedImageDataAcrossLyricUpdates() throws Exception {
        Bitmap source = Bitmap.createBitmap(720, 360, Bitmap.Config.ARGB_8888);
        source.eraseColor(android.graphics.Color.BLUE);
        service.useArtworkFixture = true;
        service.artworkFixture = source;
        String path = "/data/user/0/cc.baka.music/cache/cover.image";
        try {
            java.util.Map<String, Object> extras = java.util.Collections.singletonMap("artCacheFile", path);
            service.setMetadata(service.prepareMetadata(service.createMediaMetadata(
                    "song", "First lyric", null, "Singer", null, 120000L,
                    "file://" + path, true, null, null, null,
                    RatingCompat.newHeartRating(false), extras)));
            androidx.media3.common.MediaMetadata first = session.getPlayer().getMediaMetadata();
            assertNull(first.artworkUri);
            assertNotNull(first.artworkData);
            assertTrue(first.artworkData.length <= 128 * 1024);
            assertEquals(Integer.valueOf(androidx.media3.common.MediaMetadata.PICTURE_TYPE_FRONT_COVER), first.artworkDataType);
            Bitmap decoded = BitmapFactory.decodeByteArray(first.artworkData, 0, first.artworkData.length);
            assertNotNull(decoded);
            assertEquals(320, decoded.getWidth());
            assertEquals(160, decoded.getHeight());
            decoded.recycle();
            // A title-only update reuses the prepared image without its file.
            service.artworkFixture = null;
            service.setMetadata(service.prepareMetadata(service.createMediaMetadata(
                    "song", "Second lyric", null, "Singer", null, 120000L,
                    "file://" + path, true, null, null, null,
                    RatingCompat.newHeartRating(false), extras)));
            androidx.media3.common.MediaMetadata second = session.getPlayer().getMediaMetadata();
            assertEquals("Second lyric", second.title.toString());
            assertNull(second.artworkUri);
            assertArrayEquals(first.artworkData, second.artworkData);
        } finally {
            source.recycle();
        }
    }

    @Test public void unloadedPrivateArtworkIsNeverAdvertisedAsAReadableSystemUri() {
        for (java.util.Map<String, Object> extras : Arrays.asList(
                java.util.Collections.<String, Object>emptyMap(),
                java.util.Collections.<String, Object>singletonMap("artCacheFile", "/data/user/0/app/cache/cover.image"))) {
            androidx.media3.common.MediaMetadata metadata = AudioService.toMedia3(service.createMediaMetadata(
                    "song", "Song", null, null, null, 120000L,
                    "file:///data/user/0/app/cache/cover.image", true, null, null, null, null, extras)).mediaMetadata;
            assertNull(metadata.artworkUri);
            assertNull(metadata.artworkData);
        }
        androidx.media3.common.MediaMetadata content = AudioService.toMedia3(service.createMediaMetadata(
                "song", "Song", null, null, null, 120000L,
                "content://covers/current", true, null, null, null, null, null)).mediaMetadata;
        assertEquals(android.net.Uri.parse("content://covers/current"), content.artworkUri);
    }
    @Test public void heartMetadataAndBothMedia3RatingFormsUseSameBusinessAction() throws Exception {
        assertFalse(((HeartRating) session.getPlayer().getMediaMetadata().userRating).isHeart());
        Media3SessionCallback callback = new Media3SessionCallback(service);
        assertEquals(SessionResult.RESULT_SUCCESS, callback.onSetRating(session, null, new HeartRating(true)).get().resultCode);
        assertEquals(SessionResult.RESULT_SUCCESS, callback.onSetRating(session, null, "song", new HeartRating(false)).get().resultCode);
        assertEquals(SessionResult.RESULT_ERROR_BAD_VALUE, callback.onSetRating(session, null, "stale", new HeartRating(true)).get().resultCode);
        assertEquals(2, calls.size());
        assertTrue(calls.get(0).startsWith("onSetRating["));
    }
    @Test public void customCommandsAreLimitedToCurrentAdvertisedControls() throws Exception {
        Media3SessionCallback callback = new Media3SessionCallback(service);
        assertEquals(SessionResult.RESULT_ERROR_NOT_SUPPORTED, callback.onCustomCommand(session, null,
                new SessionCommand("unknown", Bundle.EMPTY), Bundle.EMPTY).get().resultCode);
        assertEquals(SessionResult.RESULT_SUCCESS, callback.onCustomCommand(session, null,
                new SessionCommand("toggleFavorite", Bundle.EMPTY), Bundle.EMPTY).get().resultCode);
        assertEquals(1, calls.size());
        service.handleCustomNotificationAction("unknown");
        assertEquals(1, calls.size());
    }
    @Test public void removingActivityTaskAndPauseKeepServiceSession() {
        service.onTaskRemoved(new Intent());
        publish(false);
        assertSame(session, service.onGetSession(null));
        assertFalse(Shadows.shadowOf(service).isStoppedBySelf());
    }
    @Test public void media3ControllerSeesRatingAndDispatchesCustomCommands() throws Exception {
        com.google.common.util.concurrent.ListenableFuture<androidx.media3.session.MediaController> pending =
                new androidx.media3.session.MediaController.Builder(service, session.getToken()).buildAsync();
        for (int i = 0; i < 200 && !pending.isDone(); i++) {
            Shadows.shadowOf(android.os.Looper.getMainLooper()).idle();
            Thread.sleep(5);
        }
        assertTrue("controller must connect", pending.isDone());
        androidx.media3.session.MediaController controller = pending.get();
        try {
            assertEquals("Song", controller.getMediaMetadata().title.toString());
            assertFalse(((HeartRating) controller.getMediaMetadata().userRating).isHeart());
            assertFalse(((HeartRating) controller.getMediaMetadata().overallRating).isHeart());
            assertEquals(479L, controller.getMediaMetadata().extras.getLong(OriginOsMediaAdapter.SUPPORT_EVENT));
            assertEquals(androidx.media3.session.CommandButton.ICON_HEART_UNFILLED,
                    controller.getMediaButtonPreferences().get(0).icon);
            controller.setRating(new HeartRating(true));
            controller.sendCustomCommand(new SessionCommand("toggleFavorite", Bundle.EMPTY), Bundle.EMPTY);
            for (int i = 0; i < 200 && calls.size() < 2; i++) {
                Shadows.shadowOf(android.os.Looper.getMainLooper()).idle();
                Thread.sleep(5);
            }
            assertEquals(2, calls.size());
            assertTrue(calls.get(0).startsWith("onSetRating["));
            assertTrue(calls.get(1).startsWith("onCustomAction[toggleFavorite"));
        } finally { controller.release(); }
    }

    @Test public void untrustedForeignControllerCannotConnect() throws Exception {
        MediaSession.ControllerInfo foreign = MediaSession.ControllerInfo.createTestOnlyControllerInfo(
                "foreign.app", 10, service.getApplicationInfo().uid + 1, 1, 1, false, Bundle.EMPTY, true);
        assertFalse(new Media3SessionCallback(service).onConnectAsync(session, foreign).get().isAccepted);
    }

    @Test public void recentBrowserRootAndRootSubscriptionKeepTheirContract() throws Exception {
        Media3SessionCallback callback = new Media3SessionCallback(service);
        MediaLibraryService.LibraryParams params = new MediaLibraryService.LibraryParams.Builder().setRecent(true).build();
        assertEquals("recent", callback.onGetLibraryRoot(session, null, params).get().value.mediaId);
        assertTrue(callback.onGetItem(session, null, "root").get().value.mediaMetadata.isBrowsable);
    }

    @Test public void stopRemovesForegroundOwnershipAndMalformedMediaIntentIsIgnored() {
        service.stop();
        assertTrue(Shadows.shadowOf(service).isStoppedBySelf());
        assertFalse(service.new MediaSessionCallback().onMediaButtonEvent(new Intent(Intent.ACTION_MEDIA_BUTTON)));
    }

    @Test public void queueModeCommandsForwardAndSnapshotsPublishTheirActualValues() {
        session.getPlayer().setRepeatMode(Player.REPEAT_MODE_ONE);
        session.getPlayer().setShuffleModeEnabled(true);
        assertEquals(Arrays.asList("onSetRepeatMode[1]", "onSetShuffleMode[1]"), calls);
        service.setState(new ArrayList<>(), 0, new int[] {}, AudioProcessingState.ready,
                true, 0, 0, 1, SystemClock.elapsedRealtime(), null, null, 2, 1, false, null);
        assertEquals(Player.REPEAT_MODE_ALL, session.getPlayer().getRepeatMode());
        assertTrue(session.getPlayer().getShuffleModeEnabled());
    }

    @Test public void mediaPreferencesPreserveLyricsThenFavoriteOrderAndHeartSemantics() {
        for (boolean favorite : new boolean[] {false, true}) {
            service.setState(Arrays.asList(
                    new MediaControl("drawable/icon", "Lyrics", 0, new CustomMediaAction("desktopLyrics", null)),
                    new MediaControl(favorite ? "drawable/ic_media_favorite" : "drawable/ic_media_favorite_outline",
                            "Favorite", 0, new CustomMediaAction("toggleFavorite", null))),
                    0, new int[] {}, AudioProcessingState.ready, true, 0, 0, 1,
                    SystemClock.elapsedRealtime(), null, null, 0, 0, false, null);
            assertEquals(2, session.getMediaButtonPreferences().size());
            assertEquals("desktopLyrics", session.getMediaButtonPreferences().get(0).sessionCommand.customAction);
            androidx.media3.session.CommandButton button = session.getMediaButtonPreferences().get(1);
            assertEquals("toggleFavorite", button.sessionCommand.customAction);
            assertEquals(favorite ? androidx.media3.session.CommandButton.ICON_HEART_FILLED
                    : androidx.media3.session.CommandButton.ICON_HEART_UNFILLED, button.icon);
            assertEquals("desktopLyrics", service.controls.get(0).customAction.name);
        }
    }

    @Test public void activeNotificationReceiverDeliversPauseAndSkipWithoutStartingService() {
        MediaButtonReceiver receiver = new MediaButtonReceiver();
        org.robolectric.shadows.ShadowApplication application =
                Shadows.shadowOf((android.app.Application) service.getApplication());
        // Initial playback itself starts the foreground service.
        while (application.getNextStartedService() != null) {}
        for (long action : new long[] { PlaybackStateCompat.ACTION_PAUSE,
                PlaybackStateCompat.ACTION_PLAY, PlaybackStateCompat.ACTION_SKIP_TO_NEXT,
                PlaybackStateCompat.ACTION_SKIP_TO_PREVIOUS, PlaybackStateCompat.ACTION_STOP }) {
            android.app.PendingIntent pending = service.buildMediaButtonPendingIntent(action);
            receiver.onReceive(service, Shadows.shadowOf(pending).getSavedIntent());
        }
        assertEquals(Arrays.asList("onPause", "onPlay", "onClick[next]", "onClick[previous]", "onStop"), calls);
        assertNull(application.getNextStartedService());
    }

    @Test public void activeNotificationReceiverIgnoresKeyUpRepeatAndMalformedEvents() {
        MediaButtonReceiver receiver = new MediaButtonReceiver();
        for (android.view.KeyEvent key : new android.view.KeyEvent[] {
                new android.view.KeyEvent(android.view.KeyEvent.ACTION_UP, android.view.KeyEvent.KEYCODE_MEDIA_PAUSE),
                new android.view.KeyEvent(0, 0, android.view.KeyEvent.ACTION_DOWN, android.view.KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, 1) }) {
            receiver.onReceive(service, new Intent(Intent.ACTION_MEDIA_BUTTON).putExtra(Intent.EXTRA_KEY_EVENT, key));
        }
        receiver.onReceive(service, new Intent(Intent.ACTION_MEDIA_BUTTON));
        assertTrue(calls.isEmpty());
    }

    @Test public void dormantReceiverDoesNotRestartServiceForPause() {
        org.robolectric.shadows.ShadowApplication application =
                Shadows.shadowOf((android.app.Application) service.getApplication());
        while (application.getNextStartedService() != null) {}
        AudioService.instance = null;
        try {
            new MediaButtonReceiver().onReceive(service, Shadows.shadowOf(
                    service.buildMediaButtonPendingIntent(PlaybackStateCompat.ACTION_PAUSE)).getSavedIntent());
            assertTrue(calls.isEmpty());
            assertNull(application.getNextStartedService());
        } finally { AudioService.instance = service; }
    }

    @Test public void originSystemBrowserRequiresVerifiedUidAndSystemInstallation() throws Exception {
        int uid = service.getApplicationInfo().uid + 100;
        android.content.pm.PackageInfo info = new android.content.pm.PackageInfo();
        info.packageName = OriginOsMediaAdapter.PACKAGE;
        info.applicationInfo = new android.content.pm.ApplicationInfo();
        info.applicationInfo.packageName = info.packageName;
        info.applicationInfo.uid = uid;
        Shadows.shadowOf(service.getPackageManager()).installPackage(info);
        Media3SessionCallback callback = new Media3SessionCallback(service);
        MediaSession.ControllerInfo caller = MediaSession.ControllerInfo.createTestOnlyControllerInfo(
                info.packageName, 10, uid, 1, 1, false, Bundle.EMPTY, true);
        assertFalse(callback.onConnectAsync(session, caller).get().isAccepted);
        info.applicationInfo.flags = android.content.pm.ApplicationInfo.FLAG_SYSTEM;
        Shadows.shadowOf(service.getPackageManager()).installPackage(info);
        assertTrue(callback.onConnectAsync(session, caller).get().isAccepted);
        assertFalse(callback.onConnectAsync(session, MediaSession.ControllerInfo.createTestOnlyControllerInfo(
                info.packageName, 10, uid + 1, 1, 1, false, Bundle.EMPTY, true)).get().isAccepted);
        assertFalse(callback.onConnectAsync(session, MediaSession.ControllerInfo.createTestOnlyControllerInfo(
                info.packageName, 10, uid, 1, 1, false, Bundle.EMPTY, false)).get().isAccepted);
    }

    @Test public void originLateConnectionReadsOriginalFirstTitleAndRetainsLyrics() throws Exception {
        java.util.Map<String, Object> extras = new java.util.HashMap<>();
        extras.put("_bakaOriginalTitle", "Original song");
        extras.put(OriginOsMediaAdapter.LYRIC, "[00:01.00]First line");
        service.setMetadata(service.createMediaMetadata("first", "First line", null, "Artist", null,
                120000L, null, true, null, null, null, RatingCompat.newHeartRating(false), extras));
        // Xiaomi/generic lock screens still use title lyrics, with no Bluetooth
        // device requirement. A verified OEM system connection temporarily
        // selects the real title for the initial snapshot only.
        assertEquals("First line", session.getPlayer().getMediaMetadata().title.toString());
        Media3SessionCallback callback = new Media3SessionCallback(service);
        MediaSession.ControllerInfo spoof = MediaSession.ControllerInfo.createTestOnlyControllerInfo(
                OriginOsMediaAdapter.PACKAGE, 10, 12345, 1, 1, true, Bundle.EMPTY, true);
        callback.onConnectAsync(session, spoof).get();
        assertEquals("First line", session.getPlayer().getMediaMetadata().title.toString());
        android.content.pm.PackageInfo pkg = new android.content.pm.PackageInfo();
        pkg.packageName = OriginOsMediaAdapter.PACKAGE;
        pkg.applicationInfo = new android.content.pm.ApplicationInfo();
        pkg.applicationInfo.packageName = pkg.packageName;
        pkg.applicationInfo.uid = 12345;
        pkg.applicationInfo.flags = android.content.pm.ApplicationInfo.FLAG_SYSTEM;
        Shadows.shadowOf(service.getPackageManager()).installPackage(pkg);
        assertTrue(callback.onConnectAsync(session, spoof).get().isAccepted);
        assertEquals("Original song", session.getPlayer().getMediaMetadata().title.toString());
        java.lang.reflect.Method conversion = Class.forName("androidx.media3.session.LegacyConversions")
                .getDeclaredMethod("convertToMediaMetadataCompat", androidx.media3.common.MediaMetadata.class,
                        String.class, android.net.Uri.class, long.class, android.graphics.Bitmap.class);
        conversion.setAccessible(true);
        androidx.media3.session.legacy.MediaMetadataCompat legacy =
                (androidx.media3.session.legacy.MediaMetadataCompat) conversion.invoke(null,
                        session.getPlayer().getMediaMetadata(), "first", null, 120000L, null);
        assertEquals("Original song", legacy.getString("android.media.metadata.TITLE"));
        service.setMetadata(service.createMediaMetadata("first", "Second line", null, "Artist", null,
                120000L, null, true, null, null, null, RatingCompat.newHeartRating(false), extras));
        assertEquals("Original song", session.getPlayer().getMediaMetadata().title.toString());
        assertEquals("[00:01.00]First line", session.getSessionExtras().getString("vivomusicmix.extra.key.lyric"));
        Shadows.shadowOf(android.os.Looper.getMainLooper()).idleFor(java.time.Duration.ofSeconds(1));
        assertEquals("Second line", session.getPlayer().getMediaMetadata().title.toString());
        legacy = (androidx.media3.session.legacy.MediaMetadataCompat) conversion.invoke(null,
                session.getPlayer().getMediaMetadata(), "first", null, 120000L, null);
        assertEquals("Second line", legacy.getString("android.media.metadata.TITLE"));
        assertEquals("[00:01.00]First line", session.getSessionExtras().getString("vivomusicmix.extra.key.lyric"));
        extras.put("_bakaOriginalTitle", "Next song");
        service.setMetadata(service.createMediaMetadata("next", "Next lyric", null, "Artist", null,
                120000L, null, true, null, null, null, RatingCompat.newHeartRating(false), extras));
        assertEquals("Next lyric", session.getPlayer().getMediaMetadata().title.toString());
        service.setMetadata(service.createMediaMetadata("video", "Video title", null, null, null,
                120000L, null, true, null, null, null, null, extras));
        assertEquals("Video title", session.getPlayer().getMediaMetadata().title.toString());
    }

    @Test public void originBrowserReceivesItsProtocolRootAndInstalledCurrentItem() throws Exception {
        MediaSession.ControllerInfo caller = MediaSession.ControllerInfo.createTestOnlyControllerInfo(
                OriginOsMediaAdapter.PACKAGE, 10, service.getApplicationInfo().uid + 100,
                1, 1, true, Bundle.EMPTY, true);
        Media3SessionCallback callback = new Media3SessionCallback(service);
        assertEquals(OriginOsMediaAdapter.ROOT, callback.onGetLibraryRoot(session, caller, null).get().value.mediaId);
        assertTrue(callback.onGetItem(session, caller, OriginOsMediaAdapter.ROOT).get().value.mediaMetadata.isBrowsable);
        assertTrue(callback.onGetChildren(session, caller, OriginOsMediaAdapter.ROOT, 0, 10, null).get().value.isEmpty());
        assertEquals("song", callback.onGetChildren(session, caller, OriginOsMediaAdapter.CURRENT_LIST, 0, 10, null).get().value.get(0).mediaId);
        assertTrue(callback.onGetChildren(session, caller, OriginOsMediaAdapter.CURRENT_LIST, 1, 10, null).get().value.isEmpty());
    }

    @Test public void platformConversionRetainsOriginMaskAndBothHeartRatingFields() throws Exception {
        java.lang.reflect.Method conversion = Class.forName("androidx.media3.session.LegacyConversions")
                .getDeclaredMethod("convertToMediaMetadataCompat", androidx.media3.common.MediaMetadata.class,
                        String.class, android.net.Uri.class, long.class, android.graphics.Bitmap.class);
        conversion.setAccessible(true);
        for (boolean favorite : new boolean[] {false, true}) {
            androidx.media3.common.MediaItem item = AudioService.toMedia3(service.createMediaMetadata(
                    "song", "Song", null, null, null, 120000L, null, true, null, null, null,
                    RatingCompat.newHeartRating(favorite), null));
            androidx.media3.session.legacy.MediaMetadataCompat legacy =
                    (androidx.media3.session.legacy.MediaMetadataCompat) conversion.invoke(null, item.mediaMetadata,
                            item.mediaId, null, 120000L, null);
            assertEquals(479L, legacy.getLong(OriginOsMediaAdapter.SUPPORT_EVENT));
            assertEquals(favorite, legacy.getRating("android.media.metadata.USER_RATING").hasHeart());
            assertEquals(favorite, legacy.getRating("android.media.metadata.RATING").hasHeart());
        }
        androidx.media3.common.MediaItem video = AudioService.toMedia3(service.createMediaMetadata(
                "video", "Video", null, null, null, 120000L, null, true, null, null, null, null, null));
        assertEquals(0L, video.mediaMetadata.extras.getLong(OriginOsMediaAdapter.SUPPORT_EVENT)
                & OriginOsMediaAdapter.FAVORITE_EVENT);
    }

    @Test public void unavailableSeekIsNotAdvertised() {
        service.setState(new ArrayList<>(), 0, new int[] {}, AudioProcessingState.ready,
                false, 0, 0, 1, SystemClock.elapsedRealtime(), null, null, 0, 0, false, null);
        assertFalse(session.getPlayer().isCommandAvailable(Player.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM));
        assertFalse(session.getPlayer().isCommandAvailable(Player.COMMAND_SEEK_TO_NEXT));
    }

    @Test public void originModesRoundTripAndRejectInvalidTargets() throws Exception {
        Media3SessionCallback callback = new Media3SessionCallback(service);
        Bundle args = new Bundle();
        args.putInt(OriginOsMediaAdapter.LOOP_MODE, 3);
        assertEquals(SessionResult.RESULT_SUCCESS, callback.onCustomCommand(session, null,
                new SessionCommand(OriginOsMediaAdapter.PLAY_MODE, Bundle.EMPTY), args).get().resultCode);
        assertTrue(calls.get(0).startsWith("onCustomAction[" + OriginOsMediaAdapter.PLAY_MODE));
        args.putInt(OriginOsMediaAdapter.LOOP_MODE, 4);
        assertEquals(SessionResult.RESULT_ERROR_BAD_VALUE, callback.onCustomCommand(session, null,
                new SessionCommand(OriginOsMediaAdapter.PLAY_MODE, Bundle.EMPTY), args).get().resultCode);
        for (int[] modes : new int[][] {{2, 0, 1}, {1, 0, 2}, {2, 1, 3}, {0, 0, 1}}) {
            service.setState(service.controls, 0, new int[] {}, AudioProcessingState.ready, true,
                    0, 0, 1, SystemClock.elapsedRealtime(), null, null, modes[0], modes[1], false, null);
            assertEquals(modes[2], session.getPlayer().getMediaMetadata().extras.getLong(OriginOsMediaAdapter.LOOP_MODE));
        }
    }

    @Test public void originQueueUsesOemPagesAndStableSelectionWithoutReplacingQueue() throws Exception {
        List<android.support.v4.media.session.MediaSessionCompat.QueueItem> queue = new ArrayList<>();
        for (int i = 0; i < 51; i++) {
            android.support.v4.media.MediaMetadataCompat entry = service.createMediaMetadata("q" + i,
                    "Song " + i, null, null, null, 120000L, null, true, null, null, null,
                    RatingCompat.newHeartRating(false), null);
            queue.add(new android.support.v4.media.session.MediaSessionCompat.QueueItem(entry.getDescription(), i));
        }
        service.setQueue(queue);
        Media3SessionCallback callback = new Media3SessionCallback(service);
        Bundle extras = new Bundle(); extras.putInt(OriginOsMediaAdapter.PAGE, 0);
        MediaLibraryService.LibraryParams params = new MediaLibraryService.LibraryParams.Builder().setExtras(extras).build();
        List<androidx.media3.common.MediaItem> page = callback.onGetChildren(session, null,
                OriginOsMediaAdapter.CURRENT_LIST, 0, Integer.MAX_VALUE, params).get().value;
        assertEquals(50, page.size());
        assertEquals("q0", page.get(0).mediaId);
        assertEquals("Song 0", page.get(0).mediaMetadata.title.toString());
        assertTrue(page.get(49).mediaMetadata.extras.getBoolean(OriginOsMediaAdapter.HAS_MORE));
        assertEquals(1, page.get(49).mediaMetadata.extras.getInt(OriginOsMediaAdapter.PAGE));
        java.lang.reflect.Method conversion = Class.forName("androidx.media3.session.LegacyConversions")
                .getDeclaredMethod("convertToBrowserItem", androidx.media3.common.MediaItem.class, android.graphics.Bitmap.class);
        conversion.setAccessible(true);
        androidx.media3.session.legacy.MediaBrowserCompat.MediaItem legacy =
                (androidx.media3.session.legacy.MediaBrowserCompat.MediaItem) conversion.invoke(null, page.get(49), null);
        assertTrue(legacy.isPlayable());
        assertTrue(legacy.getDescription().getExtras().getBoolean(OriginOsMediaAdapter.HAS_MORE));
        assertEquals(1, legacy.getDescription().getExtras().getInt(OriginOsMediaAdapter.PAGE));
        extras.putInt(OriginOsMediaAdapter.PAGE, 1);
        params = new MediaLibraryService.LibraryParams.Builder().setExtras(extras).build();
        page = callback.onGetChildren(session, null, OriginOsMediaAdapter.CURRENT_LIST, 0, Integer.MAX_VALUE, params).get().value;
        assertEquals(1, page.size()); assertEquals("q50", page.get(0).mediaId);
        assertFalse(page.get(0).mediaMetadata.extras.getBoolean(OriginOsMediaAdapter.HAS_MORE));
        List<androidx.media3.common.MediaItem> resolved = callback.onAddMediaItems(session, null, page).get();
        service.sessionPlayer.handleSetMediaItems(resolved, 0, 0);
        assertTrue(calls.contains("onSkipToQueueItem[50]"));
        assertEquals(51, session.getPlayer().getMediaItemCount());
    }

    @Test public void originLyricsUseSessionExtrasAndClearOnTrackChange() {
        service.setMetadata(service.createMediaMetadata("song", "Song", null, null, null,
                120000L, null, true, null, null, null, RatingCompat.newHeartRating(false),
                java.util.Collections.singletonMap(OriginOsMediaAdapter.LYRIC, "[00:01.000]Hello")));
        Bundle extras = session.getSessionExtras();
        assertEquals("vivomusicmix.extra.lrc_change", extras.getString("vivomusicmix.meida.extra.key.action"));
        assertEquals("song", extras.getString("vivomusicmix.extra.key.meidia_id"));
        assertEquals("[00:01.000]Hello", extras.getString("vivomusicmix.extra.key.lyric"));
        service.setMetadata(service.createMediaMetadata("next", "Next", null, null, null,
                120000L, null, true, null, null, null, RatingCompat.newHeartRating(false), null));
        assertEquals("", session.getSessionExtras().getString("vivomusicmix.extra.key.lyric"));
        assertEquals("next", session.getSessionExtras().getString("vivomusicmix.extra.key.meidia_id"));
    }

    private MediaSession.ControllerInfo installedOriginController() {
        android.content.pm.PackageInfo pkg = new android.content.pm.PackageInfo();
        pkg.packageName = OriginOsMediaAdapter.PACKAGE;
        pkg.applicationInfo = new android.content.pm.ApplicationInfo();
        pkg.applicationInfo.packageName = pkg.packageName;
        pkg.applicationInfo.uid = 12345;
        pkg.applicationInfo.flags = android.content.pm.ApplicationInfo.FLAG_SYSTEM;
        Shadows.shadowOf(service.getPackageManager()).installPackage(pkg);
        return MediaSession.ControllerInfo.createTestOnlyControllerInfo(
                pkg.packageName, 10, 12345, 1, 1, true, Bundle.EMPTY, true);
    }

    @Test public void lateLegacyBrowserReplaysLyricsToPlatformWithoutPostConnect() throws Exception {
        service.setMetadata(service.createMediaMetadata("song", "Song", null, null, null,
                120000L, null, true, null, null, null, RatingCompat.newHeartRating(false),
                java.util.Collections.singletonMap(OriginOsMediaAdapter.LYRIC, "[00:01.00]First line")));
        Shadows.shadowOf(android.os.Looper.getMainLooper()).idle();
        Media3SessionCallback callback = new Media3SessionCallback(service);
        assertTrue(callback.onConnectAsync(session, installedOriginController()).get().isAccepted);
        // Start observing after acceptance: the OEM doesn't read initial extras,
        // and Media3's legacy browser path never invokes onPostConnect.
        List<Bundle> received = RecordingMediaSession.extrasWrites;
        received.clear();
        Shadows.shadowOf(android.os.Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(999));
        assertTrue(received.isEmpty());
        Shadows.shadowOf(android.os.Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(1));
        assertEquals(1, received.size());
        assertEquals("song", received.get(0).getString("vivomusicmix.extra.key.meidia_id"));
        assertEquals("[00:01.00]First line", received.get(0).getString("vivomusicmix.extra.key.lyric"));
    }

    @Test public void connectionReplayCoalescesAndReadsCurrentLyricsInsteadOfCapturedSong() throws Exception {
        Media3SessionCallback callback = new Media3SessionCallback(service);
        MediaSession.ControllerInfo origin = installedOriginController();
        callback.onConnectAsync(session, origin).get();
        Shadows.shadowOf(android.os.Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(500));
        callback.onConnectAsync(session, origin).get();
        service.setMetadata(service.createMediaMetadata("next", "Next", null, null, null,
                120000L, null, true, null, null, null, RatingCompat.newHeartRating(false),
                java.util.Collections.singletonMap(OriginOsMediaAdapter.LYRIC, "[00:01.00]New lyrics")));
        Shadows.shadowOf(android.os.Looper.getMainLooper()).idle();
        List<Bundle> received = RecordingMediaSession.extrasWrites;
        received.clear();
        Shadows.shadowOf(android.os.Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(500));
        assertTrue(received.isEmpty());
        Shadows.shadowOf(android.os.Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(500));
        assertEquals(1, received.size());
        assertEquals("next", received.get(0).getString("vivomusicmix.extra.key.meidia_id"));
        assertEquals("[00:01.00]New lyrics", received.get(0).getString("vivomusicmix.extra.key.lyric"));
    }
}
