package com.ryanheise.just_audio;

/** Per-player, per-load decision. A failed query is not proof of missing support. */
final class BakaAc4Policy {
    enum Capability { SUPPORTED, UNSUPPORTED, UNKNOWN }
    private volatile boolean forced;

    boolean useSoftware(String mime, boolean encrypted, Capability platform) {
        return "audio/ac4".equals(mime) && !encrypted
            && (forced || platform == Capability.UNSUPPORTED);
    }
    boolean retry(String mime, boolean encrypted, int errorCode) {
        // Media3 decoder failures only. Source/network and AudioTrack failures
        // must never turn a supported system decoder into a software decision.
        boolean decoderFailure = errorCode == 4001 || errorCode == 4003
            || errorCode == 4004 || errorCode == 4005;
        if (forced || encrypted || !"audio/ac4".equals(mime) || !decoderFailure) return false;
        forced = true;
        return true;
    }
    void reset() { forced = false; }
}
