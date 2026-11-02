package com.ryanheise.audioservice;

import android.content.Intent;
import android.os.Bundle;
import android.support.v4.media.MediaBrowserCompat;
import android.support.v4.media.MediaMetadataCompat;
import android.support.v4.media.RatingCompat;
import androidx.media3.common.MediaItem;
import androidx.media3.common.MediaMetadata;
import androidx.media3.common.HeartRating;
import androidx.media3.common.Rating;
import androidx.media3.session.MediaLibraryService.LibraryParams;
import androidx.media3.session.MediaLibraryService.MediaLibrarySession;
import androidx.media3.session.MediaSession;
import androidx.media3.session.SessionCommand;
import androidx.media3.session.SessionResult;
import androidx.media3.session.LibraryResult;
import com.google.common.collect.ImmutableList;
import com.google.common.util.concurrent.Futures;
import com.google.common.util.concurrent.ListenableFuture;
import com.google.common.util.concurrent.SettableFuture;
import java.util.ArrayList;
import java.util.List;

/** Android controller protocol adapter. Business commands stay in the shared core. */
@SuppressWarnings("deprecation")
final class Media3SessionCallback implements MediaLibrarySession.Callback {
    private final AudioService service;

    Media3SessionCallback(AudioService service) { this.service = service; }
    @Override
    public ListenableFuture<MediaSession.ConnectionResult> onConnectAsync(
            MediaSession session, MediaSession.ControllerInfo controller) {
        // Only this application's controller and the OS may issue transport commands.
        if (controller.getUid() != service.getApplicationInfo().uid && !controller.isTrusted()
                && !OriginOsMediaAdapter.isSystemController(service, controller)) {
            AudioServicePlugin.logMediaEvent("controller rejected: " + controller.getPackageName());
            return Futures.immediateFuture(MediaSession.ConnectionResult.reject());
        }
        AudioServicePlugin.logMediaEvent("controller accepted: " + controller.getPackageName()
                + "; trusted=" + controller.isTrusted());
        return Futures.immediateFuture(new MediaSession.ConnectionResult.AcceptedResultBuilder(session, controller)
                .setAvailableSessionCommands(service.availableSessionCommands())
                .setAvailablePlayerCommands(MediaSession.ConnectionResult.DEFAULT_PLAYER_COMMANDS).build());
    }

    @Override
    public boolean onMediaButtonEvent(MediaSession session, MediaSession.ControllerInfo controller, Intent intent) {
        return service.mediaSessionCallback.onMediaButtonEvent(intent);
    }

    @Override
    public ListenableFuture<SessionResult> onCustomCommand(MediaSession session,
            MediaSession.ControllerInfo controller, SessionCommand command, Bundle args) {
        boolean advertised = false;
        for (MediaControl control : service.controls) {
            if (control.customAction != null && control.customAction.name.equals(command.customAction)) advertised = true;
        }
        AudioServicePlugin.logMediaEvent("custom command=" + command.customAction
                + "; controller=" + (controller == null ? "unknown" : controller.getPackageName())
                + "; advertised=" + advertised);
        if (!advertised) return Futures.immediateFuture(new SessionResult(SessionResult.RESULT_ERROR_NOT_SUPPORTED));
        service.mediaSessionCallback.onCustomAction(command.customAction, args);
        return Futures.immediateFuture(new SessionResult(SessionResult.RESULT_SUCCESS));
    }

    @Override
    public ListenableFuture<SessionResult> onSetRating(MediaSession session,
            MediaSession.ControllerInfo controller, Rating rating) {
        AudioServicePlugin.logMediaEvent("rating received; heart=" + (rating instanceof HeartRating)
                + "; controller=" + (controller == null ? "unknown" : controller.getPackageName())
                + "; rated=" + rating.isRated());
        if (!(rating instanceof HeartRating) || !rating.isRated()) {
            return Futures.immediateFuture(new SessionResult(SessionResult.RESULT_ERROR_NOT_SUPPORTED));
        }
        service.mediaSessionCallback.onSetRating(RatingCompat.newHeartRating(((HeartRating) rating).isHeart()));
        return Futures.immediateFuture(new SessionResult(SessionResult.RESULT_SUCCESS));
    }

    @Override
    public ListenableFuture<SessionResult> onSetRating(MediaSession session,
            MediaSession.ControllerInfo controller, String mediaId, Rating rating) {
        if (!mediaId.equals(service.sessionPlayer.getCurrentMediaItem() == null ? "" : service.sessionPlayer.getCurrentMediaItem().mediaId)) {
            AudioServicePlugin.logMediaEvent("rating rejected: stale media ID");
            return Futures.immediateFuture(new SessionResult(SessionResult.RESULT_ERROR_BAD_VALUE));
        }
        return onSetRating(session, controller, rating);
    }

    @Override
    public ListenableFuture<LibraryResult<MediaItem>> onGetLibraryRoot(MediaLibrarySession session,
            MediaSession.ControllerInfo browser, LibraryParams params) {
        String root = browser != null && OriginOsMediaAdapter.PACKAGE.equals(browser.getPackageName())
                ? OriginOsMediaAdapter.ROOT : params != null && params.isRecent ? "recent" : "root";
        AudioServicePlugin.logMediaEvent("browser root=" + root);
        return Futures.immediateFuture(LibraryResult.ofItem(rootItem(root),
                new LibraryParams.Builder().setExtras(service.getConfig().getBrowsableRootExtras() == null
                        ? Bundle.EMPTY : service.getConfig().getBrowsableRootExtras()).build()));
    }

    @Override
    public ListenableFuture<LibraryResult<MediaItem>> onGetItem(MediaLibrarySession session,
            MediaSession.ControllerInfo browser, String mediaId) {
        if ("root".equals(mediaId) || "recent".equals(mediaId) || OriginOsMediaAdapter.ROOT.equals(mediaId)
                || OriginOsMediaAdapter.isCurrentList(mediaId)) {
            return Futures.immediateFuture(LibraryResult.ofItem(rootItem(mediaId), null));
        }
        SettableFuture<LibraryResult<MediaItem>> future = SettableFuture.create();
        if (AudioService.listener == null) return Futures.immediateFuture(LibraryResult.ofError(SessionResult.RESULT_ERROR_SESSION_DISCONNECTED));
        AudioService.listener.onLoadItem(mediaId, new AudioService.BridgeResult<MediaBrowserCompat.MediaItem>() {
            public void sendResult(MediaBrowserCompat.MediaItem item) {
                if (item == null) future.set(LibraryResult.ofError(SessionResult.RESULT_ERROR_BAD_VALUE));
                else future.set(LibraryResult.ofItem(browserItem(item), null));
            }
            public void sendError(Bundle error) { future.set(LibraryResult.ofError(SessionResult.RESULT_ERROR_UNKNOWN)); }
        });
        return future;
    }

    private MediaItem rootItem(String id) {
        return new MediaItem.Builder().setMediaId(id).setMediaMetadata(new MediaMetadata.Builder()
                .setIsBrowsable(true).setIsPlayable(false).build()).build();
    }

    private MediaItem browserItem(MediaBrowserCompat.MediaItem item) {
        MediaMetadataCompat metadata = AudioService.getMediaMetadata(item.getMediaId());
        return AudioService.toMedia3(metadata).buildUpon().setMediaMetadata(AudioService.toMedia3(metadata).mediaMetadata.buildUpon()
                .setIsPlayable(item.isPlayable()).setIsBrowsable(item.isBrowsable()).build()).build();
    }

    private ListenableFuture<LibraryResult<ImmutableList<MediaItem>>> children(
            String parentId, String query, int page, int pageSize, LibraryParams params) {
        SettableFuture<LibraryResult<ImmutableList<MediaItem>>> future = SettableFuture.create();
        if (AudioService.listener == null) return Futures.immediateFuture(LibraryResult.ofItemList(ImmutableList.of(), params));
        AudioService.BridgeResult<List<MediaBrowserCompat.MediaItem>> result = new AudioService.BridgeResult<List<MediaBrowserCompat.MediaItem>>() {
            public void sendResult(List<MediaBrowserCompat.MediaItem> items) {
                List<MediaItem> converted = new ArrayList<>();
                // Dart's existing browser contract returns the full result; page exactly once here.
                long start = (long) page * pageSize;
                for (long i = start; i < items.size() && i - start < pageSize; i++) converted.add(browserItem(items.get((int) i)));
                future.set(LibraryResult.ofItemList(converted, params));
            }
            public void sendError(Bundle error) { future.set(LibraryResult.ofError(SessionResult.RESULT_ERROR_UNKNOWN)); }
        };
        if (query == null) AudioService.listener.onLoadChildren(parentId, result, params == null ? null : params.extras);
        else AudioService.listener.onSearch(query, params == null ? null : params.extras, result);
        return future;
    }

    @Override
    public ListenableFuture<LibraryResult<ImmutableList<MediaItem>>> onGetChildren(MediaLibrarySession session,
            MediaSession.ControllerInfo browser, String parentId, int page, int pageSize, LibraryParams params) {
        if (OriginOsMediaAdapter.ROOT.equals(parentId)) {
            return Futures.immediateFuture(LibraryResult.ofItemList(ImmutableList.of(), params));
        }
        if (OriginOsMediaAdapter.isCurrentList(parentId)) {
            if (page < 0 || pageSize <= 0) return Futures.immediateFuture(LibraryResult.ofError(SessionResult.RESULT_ERROR_BAD_VALUE));
            List<MediaItem> items = new ArrayList<>();
            // Export the installed session timeline, leaving queue ordering to Rust.
            androidx.media3.common.Player player = session.getPlayer();
            long start = Math.max(0, player.getCurrentMediaItemIndex()) + (long) page * pageSize;
            for (long i = start; i < player.getMediaItemCount() && i - start < pageSize; i++) {
                items.add(player.getMediaItemAt((int) i));
            }
            return Futures.immediateFuture(LibraryResult.ofItemList(items, params));
        }
        return children(parentId, null, page, pageSize, params);
    }

    @Override
    public ListenableFuture<LibraryResult<Void>> onSearch(MediaLibrarySession session,
            MediaSession.ControllerInfo browser, String query, LibraryParams params) {
        // Signal availability; getSearchResult performs the actual bounded page request.
        session.notifySearchResultChanged(browser, query, Integer.MAX_VALUE, params);
        return Futures.immediateFuture(LibraryResult.ofVoid());
    }

    @Override
    public ListenableFuture<LibraryResult<ImmutableList<MediaItem>>> onGetSearchResult(MediaLibrarySession session,
            MediaSession.ControllerInfo browser, String query, int page, int pageSize, LibraryParams params) {
        return children(null, query, page, pageSize, params);
    }
}
