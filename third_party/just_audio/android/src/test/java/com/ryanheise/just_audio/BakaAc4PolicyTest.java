package com.ryanheise.just_audio;

import org.junit.Test;
import static org.junit.Assert.*;

public class BakaAc4PolicyTest {
    @Test public void systemSupportAndUnknownNeverSelectSoftware() {
        BakaAc4Policy policy = new BakaAc4Policy();
        assertFalse(policy.useSoftware("audio/ac4", false, BakaAc4Policy.Capability.SUPPORTED));
        assertFalse(policy.useSoftware("audio/ac4", false, BakaAc4Policy.Capability.UNKNOWN));
        assertTrue(policy.useSoftware("audio/ac4", false, BakaAc4Policy.Capability.UNSUPPORTED));
        assertFalse(policy.useSoftware("audio/ac4", true, BakaAc4Policy.Capability.UNSUPPORTED));
        assertFalse(policy.useSoftware("audio/aac", false, BakaAc4Policy.Capability.UNSUPPORTED));
    }
    @Test public void decoderFailureRetriesOnceAndNextLoadRestoresSystem() {
        BakaAc4Policy policy = new BakaAc4Policy();
        assertTrue(policy.retry("audio/ac4", false, 4001));
        assertTrue(policy.useSoftware("audio/ac4", false, BakaAc4Policy.Capability.SUPPORTED));
        assertFalse(policy.retry("audio/ac4", false, 4003));
        policy.reset();
        assertFalse(policy.useSoftware("audio/ac4", false, BakaAc4Policy.Capability.SUPPORTED));
        assertTrue(policy.retry("audio/ac4", false, 4003));
    }
    @Test public void sourceNetworkAndSinkFailuresDoNotChangePolicy() {
        BakaAc4Policy policy = new BakaAc4Policy();
        for (int code : new int[] {1000, 1002, 2001, 2002, 2004, 3003, 4002, 5001, 5002})
            assertFalse(policy.retry("audio/ac4", false, code));
        assertFalse(policy.retry("audio/aac", false, 4001));
        assertFalse(policy.retry("audio/ac4", true, 4001));
        assertFalse(policy.useSoftware("audio/ac4", false, BakaAc4Policy.Capability.SUPPORTED));
    }
}
