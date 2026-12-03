package com.ryanheise.audioservice;

import android.os.Handler;
import android.os.SystemClock;
import android.util.Log;
import com.google.common.util.concurrent.ListenableFuture;
import com.google.common.util.concurrent.SettableFuture;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CancellationException;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.TimeoutException;
import java.util.function.Consumer;

/** One main-thread-owned startup sequence. Completion remains available to late configure callers. */
final class ServiceConnectionRetry<T> {
    static final int MAX_ATTEMPTS = 3;
    static final long ATTEMPT_TIMEOUT_MS = 5000;
    private static final long[] RETRY_DELAYS_MS = {250, 750};

    interface Factory<T> { ListenableFuture<T> connect() throws Exception; }

    private final Handler handler;
    private final Factory<T> factory;
    private final Consumer<ListenableFuture<T>> release;
    private final Consumer<String> diagnostic;
    private final SettableFuture<T> result = SettableFuture.create();
    private final List<String> failures = new ArrayList<>();
    private final long startedAt = SystemClock.elapsedRealtime();
    private ListenableFuture<T> pending;
    private Runnable timeout;
    private Runnable retry;
    private int attempts;
    private boolean closed;

    ServiceConnectionRetry(Handler handler, Factory<T> factory,
            Consumer<ListenableFuture<T>> release, Consumer<String> diagnostic) {
        this.handler = handler;
        this.factory = factory;
        this.release = release;
        this.diagnostic = diagnostic;
    }

    ListenableFuture<T> result() { return result; }
    int attempts() { return attempts; }
    List<String> failures() { return new ArrayList<>(failures); }

    void start() {
        if (!closed && attempts == 0) attempt();
    }

    private void attempt() {
        retry = null;
        if (closed || result.isDone()) return;
        attempts++;
        event("start", null);
        try {
            final ListenableFuture<T> current = factory.connect();
            pending = current;
            timeout = () -> failed(current, new TimeoutException("Audio service connection timed out"));
            handler.postDelayed(timeout, ATTEMPT_TIMEOUT_MS);
            current.addListener(() -> completed(current), runnable -> handler.post(runnable));
        } catch (Exception error) {
            failed(pending, error);
        }
    }

    private void completed(ListenableFuture<T> current) {
        if (closed || pending != current || result.isDone()) return;
        try {
            T value = current.get();
            handler.removeCallbacks(timeout);
            timeout = null;
            event("connected", null);
            result.set(value);
            // Retain ownership until close(), including a completed successful future.
        } catch (Exception error) {
            failed(current, error);
        }
    }

    private void failed(ListenableFuture<T> current, Throwable error) {
        if (closed || result.isDone() || pending != current) return;
        if (timeout != null) handler.removeCallbacks(timeout);
        timeout = null;
        pending = null; // Fence synchronous cancellation listeners before release.
        if (current != null) release.accept(current);
        Throwable cause = unwrap(error);
        failures.add("attempt=" + attempts + "; " + describe(cause));
        event("failed", cause);
        if (attempts >= MAX_ATTEMPTS) {
            event("exhausted", cause);
            result.setException(cause);
        } else {
            long delay = RETRY_DELAYS_MS[attempts - 1];
            event("retry; delayMs=" + delay, null);
            retry = this::attempt;
            handler.postDelayed(retry, delay);
        }
    }

    void close() {
        if (closed) return;
        closed = true;
        if (retry != null) handler.removeCallbacks(retry);
        if (timeout != null) handler.removeCallbacks(timeout);
        retry = null;
        timeout = null;
        ListenableFuture<T> retired = pending;
        pending = null;
        if (retired != null) release.accept(retired);
        event("cancelled", null);
        result.setException(new CancellationException("Audio service connection owner detached"));
    }

    static Throwable unwrap(Throwable error) {
        while (error instanceof ExecutionException && error.getCause() != null) error = error.getCause();
        return error;
    }

    static String describe(Throwable error) {
        String details = error + "\n" + Log.getStackTraceString(error);
        return details.substring(0, Math.min(details.length(), 6000));
    }

    private void event(String state, Throwable error) {
        String message = "audio connection " + state + "; attempt=" + attempts + "/" + MAX_ATTEMPTS
                + "; elapsedMs=" + (SystemClock.elapsedRealtime() - startedAt);
        if (error != null) {
            message += "; cause=" + describe(error);
        }
        diagnostic.accept(message);
    }
}
