package com.ryanheise.audioservice;

import android.os.Looper;
import androidx.media3.common.Player;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.Set;

/** Service lifetime for physical players; no queue, focus or playback policy lives here. */
public final class PlaybackEngineRegistry {
    public interface Factory<T extends Player> { T create(); }

    public static final class Lease<T extends Player> implements AutoCloseable {
        private final T player;
        private final Runnable beforeRelease;
        private AudioService owner;
        private boolean closed;

        private Lease(T player, Runnable beforeRelease) {
            this.player = player;
            this.beforeRelease = beforeRelease;
            owner = activeService;
        }

        public T getPlayer() {
            checkThread();
            if (closed) throw new IllegalStateException("Playback engine lease is closed");
            return player;
        }

        @Override public void close() {
            checkThread();
            if (closed) return;
            closed = true;
            engines.remove(this);
            // Detach the bridge/listeners before Player.release can emit callbacks.
            try { beforeRelease.run(); }
            finally { player.release(); }
        }
    }

    private static final Set<Lease<?>> engines = new HashSet<>();
    private static AudioService activeService;

    private PlaybackEngineRegistry() {}

    public static <T extends Player> Lease<T> create(Factory<T> factory, Runnable beforeRelease) {
        checkThread();
        Lease<T> lease = new Lease<>(factory.create(), beforeRelease);
        engines.add(lease);
        return lease;
    }

    static void attach(AudioService service) {
        checkThread();
        activeService = service;
        // Flutter may configure audio attributes before the service bind completes.
        // These players are already registered; startup adopts them, never duplicates them.
        for (Lease<?> engine : engines) if (engine.owner == null) engine.owner = service;
    }

    static void detach(AudioService service) {
        checkThread();
        if (activeService == service) activeService = null;
        for (Lease<?> engine : new ArrayList<>(engines)) {
            if (engine.owner != service) continue;
            try { engine.close(); }
            catch (RuntimeException error) {
                android.util.Log.e("BakaPlayback", "Failed to release service-owned player", error);
            }
        }
    }

    static int ownedCount(AudioService service) {
        int count = 0;
        for (Lease<?> engine : engines) if (engine.owner == service) count++;
        return count;
    }

    private static void checkThread() {
        if (Looper.myLooper() != Looper.getMainLooper()) {
            throw new IllegalStateException("Playback engines must be accessed on the main thread");
        }
    }
}
