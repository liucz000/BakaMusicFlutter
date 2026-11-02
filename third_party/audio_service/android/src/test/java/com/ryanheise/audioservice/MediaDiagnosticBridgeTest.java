package com.ryanheise.audioservice;

import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.StandardMethodCodec;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.nio.ByteBuffer;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;
import static org.junit.Assert.*;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = 36, manifest = Config.NONE)
@SuppressWarnings("deprecation")
public class MediaDiagnosticBridgeTest {
    @Test public void diagnosticsReachHandlerWithoutLogcatAndWaitForFlutterReadiness() throws Exception {
        List<MethodCall> received = new ArrayList<>();
        BinaryMessenger messenger = (BinaryMessenger) Proxy.newProxyInstance(
                BinaryMessenger.class.getClassLoader(), new Class<?>[] { BinaryMessenger.class },
                (proxy, method, args) -> {
                    if (method.getName().equals("send")) {
                        assertEquals("com.ryanheise.audio_service.handler.methods", args[0]);
                        ByteBuffer bytes = ((ByteBuffer) args[1]).duplicate();
                        bytes.flip();
                        received.add(StandardMethodCodec.INSTANCE.decodeMethodCall(bytes));
                    }
                    return null;
                });
        Field handlerField = AudioServicePlugin.class.getDeclaredField("audioHandlerInterface");
        Field readyField = AudioServicePlugin.class.getDeclaredField("flutterReady");
        handlerField.setAccessible(true);
        readyField.setAccessible(true);
        Object previousHandler = handlerField.get(null);
        boolean previouslyReady = readyField.getBoolean(null);
        Constructor<?> constructor = handlerField.getType().getDeclaredConstructor(BinaryMessenger.class);
        constructor.setAccessible(true);
        Object handler = constructor.newInstance(messenger);
        try {
            handlerField.set(null, handler);
            readyField.setBoolean(null, false);
            AudioServicePlugin.logMediaEvent("controller accepted: system");
            assertTrue(received.isEmpty());
            readyField.setBoolean(null, true);
            Method flush = handler.getClass().getDeclaredMethod("invokePendingMethods");
            flush.setAccessible(true);
            flush.invoke(handler);
            assertEquals(1, received.size());
            assertEquals("customAction", received.get(0).method);
            Map<?, ?> arguments = (Map<?, ?>) received.get(0).arguments;
            assertEquals("_bakaMediaDiagnostic", arguments.get("name"));
            assertEquals("controller accepted: system", ((Map<?, ?>) arguments.get("extras")).get("message"));
            flush.invoke(handler);
            assertEquals(1, received.size());
        } finally {
            handlerField.set(null, previousHandler);
            readyField.setBoolean(null, previouslyReady);
            Method destroy = handler.getClass().getDeclaredMethod("destroy");
            destroy.setAccessible(true);
            destroy.invoke(handler);
        }
    }
}
