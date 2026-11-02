package com.ryanheise.audioservice;

import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.os.Bundle;
import androidx.media3.session.MediaSession;

/** Wire constants verified against the supplied Qishui 21.3.0 DEX, not playback policy. */
final class OriginOsMediaAdapter {
    static final String PACKAGE = "com.vivo.musicwidgetmix";
    static final String ROOT = "VIVO_MUSIC_MIX_ROOT";
    static final String CURRENT_LIST = "vivomusicmix_current_list";
    static final String SUPPORT_EVENT = "vivomusicmix.media.metadata.support_event";
    static final String LOOP_MODE = "vivomusicmix.media.metadata.LOOP_MODE";
    static final String PLAY_MODE = "vivomusicmix.media.action.PLAY_MODE";
    static final String LYRIC = "_bakaOriginLyric";
    static final String PAGE = "vivomusicmix_key_media_page";
    static final String HAS_MORE = "vivomusicmix_key_has_more";
    // Optional flags verified against Origin Player 17.0.9.1.
    static final long BASE_EVENTS = 2L | 4L;
    static final long FAVORITE_EVENT = 64L;
    static final long MUSIC_EVENTS = 1L | 8L | 16L | 128L | 256L;

    private OriginOsMediaAdapter() {}

    static boolean isCurrentList(String id) { return id.contains(CURRENT_LIST); }

    static Bundle metadataExtras(boolean supportsFavorite) {
        Bundle extras = new Bundle();
        extras.putLong(SUPPORT_EVENT, BASE_EVENTS | (supportsFavorite ? FAVORITE_EVENT | MUSIC_EVENTS : 0));
        return extras;
    }

    static int loopMode(int repeatMode, boolean shuffle) {
        return repeatMode == 1 ? 2 : shuffle ? 3 : 1;
    }

    static boolean isSystemController(Context context, MediaSession.ControllerInfo controller) {
        if (!PACKAGE.equals(controller.getPackageName()) || !controller.isPackageNameVerified()) return false;
        try {
            ApplicationInfo app = context.getPackageManager().getApplicationInfo(PACKAGE, 0);
            return app.uid == controller.getUid()
                    && (app.flags & (ApplicationInfo.FLAG_SYSTEM | ApplicationInfo.FLAG_UPDATED_SYSTEM_APP)) != 0;
        } catch (PackageManager.NameNotFoundException error) {
            return false;
        }
    }
}
