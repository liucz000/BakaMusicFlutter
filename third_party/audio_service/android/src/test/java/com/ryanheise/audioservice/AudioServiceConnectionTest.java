package com.ryanheise.audioservice;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import androidx.media3.session.MediaBrowser;
import com.google.common.util.concurrent.SettableFuture;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.time.Duration;
import java.util.HashMap;
import java.util.Map;
import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.Shadows;
import org.robolectric.annotation.Config;
import org.robolectric.annotation.LooperMode;
import static org.junit.Assert.*;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = 36, manifest = Config.NONE)
@LooperMode(LooperMode.Mode.PAUSED)
public class AudioServiceConnectionTest {
    private ServiceConnectionRetry<MediaBrowser> connection;
    private Object client;
    private Method configure;
    private final SettableFuture<MediaBrowser> pending = SettableFuture.create();
    private final Map<Field, Object> original = new HashMap<>();

    static class Reply implements MethodChannel.Result {
        int calls;
        String code;
        Object details;
        @Override public void success(Object value) { calls++; }
        @Override public void error(String code, String message, Object details) {
            calls++;
            this.code = code;
            this.details = details;
        }
        @Override public void notImplemented() { fail(); }
    }

    private Field field(String name) throws Exception {
        Field field = AudioServicePlugin.class.getDeclaredField(name);
        field.setAccessible(true);
        return field;
    }

    @Before public void setUp() throws Exception {
        for (String name : new String[] {"browserConnection", "mediaBrowser", "configureResult",
                "mainClientInterface", "audioHandlerInterface", "flutterReady"}) {
            Field field = field(name);
            original.put(field, field.get(null));
            field.set(null, name.equals("flutterReady") ? false : null);
        }
        BinaryMessenger messenger = (BinaryMessenger) Proxy.newProxyInstance(
                BinaryMessenger.class.getClassLoader(), new Class<?>[] {BinaryMessenger.class},
                (proxy, method, args) -> null);
        Class<?> type = Class.forName(AudioServicePlugin.class.getName() + "$ClientInterface");
        Constructor<?> constructor = type.getDeclaredConstructor(BinaryMessenger.class);
        constructor.setAccessible(true);
        client = constructor.newInstance(messenger);
        Method setContext = type.getDeclaredMethod("setContext", Context.class);
        setContext.setAccessible(true);
        setContext.invoke(client, RuntimeEnvironment.getApplication());
        configure = type.getDeclaredMethod("onMethodCall", MethodCall.class, MethodChannel.Result.class);
        configure.setAccessible(true);
        connection = new ServiceConnectionRetry<>(new Handler(Looper.getMainLooper()),
                () -> pending, future -> future.cancel(false), message -> {});
        field("browserConnection").set(null, connection);
    }

    @After public void tearDown() throws Exception {
        connection.close();
        Object bridge = field("audioHandlerInterface").get(null);
        if (bridge != null) {
            Method destroy = bridge.getClass().getDeclaredMethod("destroy");
            destroy.setAccessible(true);
            destroy.invoke(bridge);
        }
        for (Map.Entry<Field, Object> entry : original.entrySet()) entry.getKey().set(null, entry.getValue());
    }

    private void configure(Reply reply) throws Exception {
        Map<String, Object> config = new HashMap<>();
        for (String name : new String[] {"androidNotificationClickStartsActivity", "androidNotificationOngoing",
                "androidResumeOnClick", "androidShowNotificationBadge", "androidStopForegroundOnPause"}) {
            config.put(name, false);
        }
        config.put("androidNotificationChannelId", "test.playback");
        config.put("androidNotificationChannelName", "Playback");
        config.put("androidNotificationIcon", "drawable/ic_stat_music");
        Map<String, Object> args = new HashMap<>();
        args.put("config", config);
        configure.invoke(client, new MethodCall("configure", args), reply);
    }

    private void flush(long millis) {
        Shadows.shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(millis));
    }

    @Test public void exhaustedBeforeConfigureReportsOriginalNativeCause() throws Exception {
        pending.setException(new SecurityException("OS refused binding"));
        connection.start();
        flush(1000);
        Reply reply = new Reply();
        configure(reply);
        assertEquals(1, reply.calls);
        assertEquals("SERVICE_CONNECTION_FAILED", reply.code);
        Map<?, ?> details = (Map<?, ?>) reply.details;
        assertEquals(3, details.get("attempts"));
        assertTrue(details.get("cause").toString().contains("OS refused binding"));
        assertTrue(details.get("stackTrace").toString().contains("SecurityException"));
    }

    @Test public void failureDuringConfigureSettlesOnceAndRejectsDuplicateWaiter() throws Exception {
        connection.start();
        Reply reply = new Reply();
        configure(reply);
        assertEquals(0, reply.calls);
        Reply duplicate = new Reply();
        configure(duplicate);
        assertEquals("SERVICE_CONFIGURATION_PENDING", duplicate.code);
        Method complete = AudioServicePlugin.class.getDeclaredMethod("completeConfigure", ServiceConnectionRetry.class);
        complete.setAccessible(true);
        connection.result().addListener(() -> {
            try { complete.invoke(null, connection); }
            catch (Exception error) { throw new AssertionError(error); }
        }, Runnable::run);
        pending.setException(new IllegalStateException("service disconnected"));
        flush(1000);
        complete.invoke(null, connection);
        assertEquals(1, reply.calls);
        assertEquals("SERVICE_CONNECTION_FAILED", reply.code);
        assertEquals(1, duplicate.calls);
    }

    @Test public void detachCancelsWaiterAndReleasesPendingConnection() throws Exception {
        connection.start();
        Reply reply = new Reply();
        configure(reply);
        Method disconnect = AudioServicePlugin.class.getDeclaredMethod("disconnect");
        disconnect.setAccessible(true);
        disconnect.invoke(new AudioServicePlugin());
        flush(20000);
        assertTrue(pending.isCancelled());
        assertEquals(1, reply.calls);
        assertEquals("SERVICE_CONNECTION_FAILED", reply.code);
        assertNull(field("browserConnection").get(null));
    }
}
