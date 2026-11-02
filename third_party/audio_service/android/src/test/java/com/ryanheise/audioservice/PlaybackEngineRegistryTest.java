package com.ryanheise.audioservice;

import androidx.media3.common.Player;
import java.lang.reflect.Proxy;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.Robolectric;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;
import org.robolectric.android.controller.ServiceController;
import static org.junit.Assert.*;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = 36, manifest = Config.NONE)
public class PlaybackEngineRegistryTest {
    private Player player(int[] releases, int[] detached) {
        return (Player) Proxy.newProxyInstance(Player.class.getClassLoader(),
                new Class<?>[] { Player.class }, (proxy, method, args) -> {
                    if (method.getName().equals("release")) {
                        assertEquals(1, detached[0]);
                        releases[0]++;
                    }
                    return null;
                });
    }

    @Test public void serviceAdoptsEarlyEngineAndReleasesItOnce() {
        int[] releases = {0}, detached = {0};
        PlaybackEngineRegistry.Lease<Player> lease = PlaybackEngineRegistry.create(
                () -> player(releases, detached), () -> detached[0]++);
        ServiceController<Media3SessionTest.TestService> lifecycle =
                Robolectric.buildService(Media3SessionTest.TestService.class).create();
        assertEquals(1, PlaybackEngineRegistry.ownedCount(lifecycle.get()));
        lifecycle.get().onTaskRemoved(new android.content.Intent());
        assertEquals(0, releases[0]);
        lifecycle.destroy();
        lease.close();
        assertEquals(1, releases[0]);
        assertEquals(0, PlaybackEngineRegistry.ownedCount(lifecycle.get()));
        assertThrows(IllegalStateException.class, lease::getPlayer);
    }

    @Test public void explicitDisposalAndRecreationHaveIndependentOwnership() {
        ServiceController<Media3SessionTest.TestService> lifecycle =
                Robolectric.buildService(Media3SessionTest.TestService.class).create();
        int[] first = {0}, second = {0}, detachedFirst = {0}, detachedSecond = {0};
        PlaybackEngineRegistry.Lease<Player> lease = PlaybackEngineRegistry.create(
                () -> player(first, detachedFirst), () -> detachedFirst[0]++);
        lease.close();
        PlaybackEngineRegistry.create(() -> player(second, detachedSecond), () -> detachedSecond[0]++);
        assertEquals(1, first[0]);
        assertEquals(1, PlaybackEngineRegistry.ownedCount(lifecycle.get()));
        lifecycle.destroy();
        assertEquals(1, first[0]);
        assertEquals(1, second[0]);
    }
}
