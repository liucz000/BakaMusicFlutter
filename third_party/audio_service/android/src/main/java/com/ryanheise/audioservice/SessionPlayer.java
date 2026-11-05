package com.ryanheise.audioservice;

import android.os.Looper;
import android.os.SystemClock;
import android.support.v4.media.MediaMetadataCompat;
import android.support.v4.media.session.MediaSessionCompat;
import android.support.v4.media.session.PlaybackStateCompat;
import androidx.media3.common.C;
import androidx.media3.common.DeviceInfo;
import androidx.media3.common.MediaItem;
import androidx.media3.common.PlaybackException;
import androidx.media3.common.PlaybackParameters;
import androidx.media3.common.Player;
import androidx.media3.common.SimpleBasePlayer;
import com.google.common.util.concurrent.Futures;
import com.google.common.util.concurrent.ListenableFuture;
import java.util.ArrayList;
import java.util.List;

/** Media3 view of the existing Rust/Dart authority. Never owns a second business queue. */
@SuppressWarnings("deprecation")
final class SessionPlayer extends SimpleBasePlayer {
    private final AudioService.MediaSessionCallback commands;
    private State state = new State.Builder().setAvailableCommands(baseCommands()).build();
    private MediaMetadataCompat metadata;
    private List<MediaSessionCompat.QueueItem> queue = new ArrayList<>();
    private long queueIndex;
    private long actions;
    private boolean originTitleSnapshot;
    private int repeatMode;
    private boolean shuffle;
    private List<MediaSessionCompat.QueueItem> queueSource;

    SessionPlayer(AudioService.MediaSessionCallback commands) {
        super(Looper.getMainLooper());
        this.commands = commands;
    }

    private static Player.Commands baseCommands() {
        return new Player.Commands.Builder().addAll(
                COMMAND_PLAY_PAUSE, COMMAND_PREPARE, COMMAND_STOP, COMMAND_RELEASE,
                COMMAND_GET_CURRENT_MEDIA_ITEM, COMMAND_GET_TIMELINE, COMMAND_GET_METADATA,
                COMMAND_SET_SPEED_AND_PITCH, COMMAND_SET_REPEAT_MODE,
                COMMAND_SET_SHUFFLE_MODE, COMMAND_GET_DEVICE_VOLUME, COMMAND_SET_MEDIA_ITEM).build();
    }

    @Override protected State getState() { return state; }

    void update(MediaMetadataCompat metadata, List<MediaSessionCompat.QueueItem> queue,
            Long queueIndex, long actions, AudioProcessingState processing, boolean playing,
            long position, long bufferedPosition, float speed, long updateTime,
            int repeatMode, int shuffleMode, String error) {
        boolean timelineChanged = this.metadata != metadata || queueSource != queue
                || this.repeatMode != repeatMode || this.shuffle != (shuffleMode != 0)
                || (queueIndex != null && this.queueIndex != queueIndex)
                || ((this.actions ^ actions) & PlaybackStateCompat.ACTION_SEEK_TO) != 0;
        this.metadata = metadata;
        this.repeatMode = repeatMode;
        this.shuffle = shuffleMode != 0;
        if (queueSource != queue) {
            this.queue = new ArrayList<>(queue);
            queueSource = queue;
        }
        if (queueIndex != null) this.queueIndex = queueIndex;
        this.actions = actions;
        Player.Commands.Builder available = baseCommands().buildUpon();
        if ((actions & PlaybackStateCompat.ACTION_SEEK_TO) != 0) available.add(COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM);
        if ((actions & PlaybackStateCompat.ACTION_SKIP_TO_NEXT) != 0) available.add(COMMAND_SEEK_TO_NEXT).add(COMMAND_SEEK_TO_NEXT_MEDIA_ITEM);
        if ((actions & PlaybackStateCompat.ACTION_SKIP_TO_PREVIOUS) != 0) available.add(COMMAND_SEEK_TO_PREVIOUS).add(COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM);
        if (!queue.isEmpty()) available.add(COMMAND_SEEK_TO_MEDIA_ITEM);
        int playback = processing == AudioProcessingState.idle || processing == AudioProcessingState.error
                ? STATE_IDLE : processing == AudioProcessingState.completed ? STATE_ENDED
                : processing == AudioProcessingState.ready ? STATE_READY : STATE_BUFFERING;
        if (metadata == null) playback = STATE_IDLE;
        long elapsed = playing && playback == STATE_READY ? Math.max(0, SystemClock.elapsedRealtime() - updateTime) : 0;
        State.Builder builder = state.buildUpon().setAvailableCommands(available.build())
                .setPlaybackState(playback).setPlayWhenReady(playing, PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST)
                .setContentPositionMs(Math.max(0, position + (long) (elapsed * speed)))
                .setContentBufferedPositionMs(PositionSupplier.getConstant(Math.max(position, bufferedPosition)))
                .setPlaybackParameters(new PlaybackParameters(speed > 0 ? speed : 1))
                .setRepeatMode(repeatMode == 1 ? REPEAT_MODE_ONE : repeatMode == 2 ? REPEAT_MODE_ALL : REPEAT_MODE_OFF)
                .setShuffleModeEnabled(shuffleMode != 0)
                .setPlayerError(error == null ? null : new PlaybackException(error, null, PlaybackException.ERROR_CODE_UNSPECIFIED));
        state = (timelineChanged ? timeline(builder) : builder).build();
        invalidateState();
    }

    void updateMetadata(MediaMetadataCompat metadata) {
        this.metadata = metadata;
        state = timeline(state.buildUpon()).build();
        invalidateState();
    }

    void beginOriginTitleSnapshot() {
        if (originTitleSnapshot) return;
        originTitleSnapshot = true;
        state = timeline(state.buildUpon()).build();
        invalidateState();
    }

    void finishOriginTitleSnapshot() {
        if (!originTitleSnapshot) return;
        originTitleSnapshot = false;
        state = timeline(state.buildUpon()).build();
        invalidateState();
    }

    void updateQueue(List<MediaSessionCompat.QueueItem> queue) {
        queueSource = queue;
        this.queue = new ArrayList<>(queue);
        state = timeline(state.buildUpon()).build();
        invalidateState();
    }

    private State.Builder timeline(State.Builder builder) {
        List<MediaItemData> items = new ArrayList<>();
        if (metadata == null) return builder.setPlaylist(items).setCurrentMediaItemIndex(C.INDEX_UNSET).setPlaybackState(STATE_IDLE);
        boolean music = metadata.getRating(MediaMetadataCompat.METADATA_KEY_USER_RATING) != null;
        int current = 0;
        if (music) for (int i = 0; i < queue.size(); i++) if (queue.get(i).getQueueId() == queueIndex) current = i;
        int count = music ? Math.max(1, queue.size()) : 1;
        for (int i = 0; i < count; i++) {
            boolean installed = !music || queue.isEmpty() || (i == current
                    && metadata.getDescription().getMediaId().equals(queue.get(i).getDescription().getMediaId()));
            MediaMetadataCompat entry = installed ? metadata : AudioService.getMediaMetadata(queue.get(i).getDescription().getMediaId());
            if (entry == null) entry = metadata;
            MediaItem item = AudioService.toMedia3(entry);
            String originalTitle = entry.getString("_bakaOriginalTitle");
            if (originTitleSnapshot && music && originalTitle != null && !originalTitle.isEmpty()) {
                item = item.buildUpon().setMediaMetadata(item.mediaMetadata.buildUpon()
                        .setTitle(originalTitle).build()).build();
            }
            android.os.Bundle extras = new android.os.Bundle(item.mediaMetadata.extras);
            extras.putLong(OriginOsMediaAdapter.LOOP_MODE,
                    OriginOsMediaAdapter.loopMode(repeatMode, shuffle));
            item = item.buildUpon().setMediaMetadata(item.mediaMetadata.buildUpon().setExtras(extras).build()).build();
            long duration = entry.containsKey(MediaMetadataCompat.METADATA_KEY_DURATION)
                    ? entry.getLong(MediaMetadataCompat.METADATA_KEY_DURATION) * 1000 : C.TIME_UNSET;
            items.add(new MediaItemData.Builder("queue:" + i + ":" + item.mediaId)
                    .setMediaItem(item).setDurationUs(duration)
                    .setIsSeekable((actions & PlaybackStateCompat.ACTION_SEEK_TO) != 0).build());
        }
        return builder.setPlaylist(items).setCurrentMediaItemIndex(current);
    }

    void updateDevice(int playbackType, Integer volumeControl, Integer maxVolume, Integer volume) {
        state = state.buildUpon().setDeviceInfo(new DeviceInfo.Builder(playbackType == 2
                ? DeviceInfo.PLAYBACK_TYPE_REMOTE : DeviceInfo.PLAYBACK_TYPE_LOCAL)
                .setMaxVolume(maxVolume == null ? 0 : maxVolume).build())
                .setDeviceVolume(volume == null ? 0 : volume).build();
        invalidateState();
    }

    @Override protected ListenableFuture<?> handleSetPlayWhenReady(boolean playing) {
        if (playing) commands.onPlay(); else commands.onPause();
        return Futures.immediateVoidFuture();
    }

    @Override protected ListenableFuture<?> handleSetMediaItems(List<MediaItem> items, int startIndex, long position) {
        if (!items.isEmpty()) {
            String id = items.get(startIndex == C.INDEX_UNSET ? 0 : startIndex).mediaId;
            for (MediaSessionCompat.QueueItem item : queue) {
                if (id.equals(item.getDescription().getMediaId())) {
                    commands.onSkipToQueueItem(item.getQueueId());
                    break;
                }
            }
        }
        return Futures.immediateVoidFuture();
    }
    @Override protected ListenableFuture<?> handlePrepare() { commands.onPrepare(); return Futures.immediateVoidFuture(); }
    @Override protected ListenableFuture<?> handleStop() { commands.onStop(); return Futures.immediateVoidFuture(); }
    @Override protected ListenableFuture<?> handleRelease() { return Futures.immediateVoidFuture(); }
    @Override protected ListenableFuture<?> handleSetRepeatMode(int mode) { commands.onSetRepeatMode(mode); return Futures.immediateVoidFuture(); }
    @Override protected ListenableFuture<?> handleSetShuffleModeEnabled(boolean enabled) { commands.onSetShuffleMode(enabled ? 1 : 0); return Futures.immediateVoidFuture(); }
    @Override protected ListenableFuture<?> handleSetPlaybackParameters(PlaybackParameters value) { commands.onSetPlaybackSpeed(value.speed); return Futures.immediateVoidFuture(); }
    @Override protected ListenableFuture<?> handleSeek(int index, long position, int command) {
        if (command == COMMAND_SEEK_TO_NEXT || command == COMMAND_SEEK_TO_NEXT_MEDIA_ITEM) commands.onSkipToNext();
        else if (command == COMMAND_SEEK_TO_PREVIOUS || command == COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM) commands.onSkipToPrevious();
        else if (index != getCurrentMediaItemIndex() && index >= 0 && index < queue.size()) commands.onSkipToQueueItem(queue.get(index).getQueueId());
        else commands.onSeekTo(position == C.TIME_UNSET ? 0 : position);
        return Futures.immediateVoidFuture();
    }
}
