package com.ryanheise.audioservice;

import android.os.Handler;
import android.os.Looper;
import com.google.common.util.concurrent.ListenableFuture;
import com.google.common.util.concurrent.SettableFuture;
import java.time.Duration;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.TimeoutException;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.Shadows;
import org.robolectric.annotation.Config;
import org.robolectric.annotation.LooperMode;
import static org.junit.Assert.*;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = 36, manifest = Config.NONE)
@LooperMode(LooperMode.Mode.PAUSED)
public class ServiceConnectionRetryTest {
    private final List<SettableFuture<String>> attempts = new ArrayList<>();
    private final List<ListenableFuture<String>> released = new ArrayList<>();
    private final List<String> diagnostics = new ArrayList<>();
    private ServiceConnectionRetry<String> connection;

    @Before public void setUp() {
        connection = new ServiceConnectionRetry<>(new Handler(Looper.getMainLooper()), () -> {
            SettableFuture<String> future = SettableFuture.create();
            attempts.add(future);
            return future;
        }, future -> {
            released.add(future);
            future.cancel(false);
        }, diagnostics::add);
    }

    private void advance(long millis) {
        Shadows.shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(millis));
    }

    private Throwable failure() throws Exception {
        try {
            connection.result().get();
            throw new AssertionError("Expected failed result");
        } catch (ExecutionException error) {
            return error.getCause();
        }
    }

    @Test public void failureBeforeConfigureRecoversAndPublishesOnlyOneSuccess() throws Exception {
        connection.start();
        attempts.get(0).setException(new IllegalStateException("binding refused"));
        advance(0);
        connection.start(); // Activity/configure must join, not reset the budget.
        advance(249);
        assertEquals(1, attempts.size());
        advance(1);
        attempts.get(1).set("connected");
        advance(0);
        assertEquals("connected", connection.result().get());
        assertEquals(1, released.size());
        advance(20000);
        assertEquals(2, attempts.size());
        connection.close();
        connection.close();
        assertEquals(2, released.size());
        assertTrue(diagnostics.stream().anyMatch(line -> line.contains("binding refused")
                && line.contains("IllegalStateException") && line.contains("attempt=1/3")));
    }

    @Test public void exhaustionRetainsRootCauseForLateConfigureAndDoesNotRestart() throws Exception {
        connection.start();
        Throwable last = null;
        for (int i = 0; i < 3; i++) {
            last = new SecurityException("bind denied " + i);
            attempts.get(i).setException(new ExecutionException(last));
            advance(0);
            if (i < 2) advance(i == 0 ? 250 : 750);
        }
        assertSame(last, failure());
        connection.start();
        advance(20000);
        assertEquals(3, attempts.size());
        assertEquals(3, released.size());
        assertEquals(3, connection.failures().size());
        assertTrue(connection.failures().get(0).contains("bind denied 0"));
        assertTrue(connection.failures().get(2).contains("bind denied 2"));
        assertTrue(diagnostics.stream().anyMatch(line -> line.contains("exhausted")));
    }

    @Test public void stalledConnectionsFinishWithinSixteenSeconds() throws Exception {
        connection.start();
        advance(16000);
        assertTrue(connection.result().isDone());
        assertTrue(failure() instanceof TimeoutException);
        assertEquals(3, attempts.size());
        assertEquals(attempts, released);
    }

    @Test public void closeDuringAttemptCancelsFutureAndSuppressesRetries() {
        connection.start();
        connection.close();
        advance(20000);
        assertTrue(connection.result().isDone());
        assertTrue(attempts.get(0).isCancelled());
        assertEquals(1, released.size());
        assertEquals(1, attempts.size());
    }

    @Test public void closeDuringBackoffRetiresScheduledRetry() {
        connection.start();
        attempts.get(0).setException(new IllegalStateException("failed"));
        advance(0);
        connection.close();
        advance(20000);
        assertEquals(1, attempts.size());
        assertEquals(1, released.size());
        assertTrue(connection.result().isDone());
    }

    @Test public void synchronousConstructionFailureUsesSameBudgetAndCause() throws Exception {
        IllegalArgumentException cause = new IllegalArgumentException("invalid session token");
        connection = new ServiceConnectionRetry<>(new Handler(Looper.getMainLooper()),
                () -> { throw cause; }, released::add, diagnostics::add);
        connection.start();
        advance(1000);
        assertSame(cause, failure());
        assertEquals(3, connection.attempts());
        assertTrue(released.isEmpty());
    }

    @Test public void timeoutFencesLateSuccessAndReleasesIt() throws Exception {
        // Simulate a release implementation where cancellation delivery is delayed.
        connection = new ServiceConnectionRetry<>(new Handler(Looper.getMainLooper()), () -> {
            SettableFuture<String> future = SettableFuture.create();
            attempts.add(future);
            return future;
        }, released::add, diagnostics::add);
        connection.start();
        advance(5000);
        advance(250);
        attempts.get(0).set("stale");
        advance(0);
        assertFalse(connection.result().isDone());
        attempts.get(1).set("current");
        advance(0);
        assertEquals("current", connection.result().get());
        assertSame(attempts.get(0), released.get(0));
        connection.close();
        assertEquals(2, released.size());
    }
}
