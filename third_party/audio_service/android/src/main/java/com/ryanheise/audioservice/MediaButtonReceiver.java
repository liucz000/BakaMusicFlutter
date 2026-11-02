package com.ryanheise.audioservice;

import android.content.Context;
import android.content.Intent;
import android.view.KeyEvent;

public class MediaButtonReceiver extends androidx.media3.session.MediaButtonReceiver {
    public static final String ACTION_NOTIFICATION_CUSTOM = "cc.baka.music.NOTIFICATION_CUSTOM";
    public static final String ACTION_NOTIFICATION_DELETE = "com.ryanheise.audioservice.intent.action.ACTION_NOTIFICATION_DELETE";

    @Override
    public void onReceive(Context context, Intent intent) {
        if (intent != null && Intent.ACTION_MEDIA_BUTTON.equals(intent.getAction())
                && AudioService.instance != null) {
            @SuppressWarnings("deprecation")
            KeyEvent event = intent.getParcelableExtra(Intent.EXTRA_KEY_EVENT);
            if (event == null || event.getAction() != KeyEvent.ACTION_DOWN || event.getRepeatCount() != 0) return;
            AudioServicePlugin.logMediaEvent("active receiver key=" + event.getKeyCode());
            AudioService.instance.mediaSessionCallback.onMediaButtonEvent(intent);
            return;
        }
        if (intent != null && ACTION_NOTIFICATION_CUSTOM.equals(intent.getAction())) {
            AudioServicePlugin.logMediaEvent("notification command="
                    + intent.getStringExtra("customAction") + "; service=" + (AudioService.instance != null));
            if (AudioService.instance != null) {
                AudioService.instance.handleCustomNotificationAction(intent.getStringExtra("customAction"));
            }
            return;
        }
        if (intent != null
                && ACTION_NOTIFICATION_DELETE.equals(intent.getAction())
                && AudioService.instance != null) {
            AudioService.instance.handleDeleteNotification();
            return;
        }
        super.onReceive(context, intent);
    }
}
