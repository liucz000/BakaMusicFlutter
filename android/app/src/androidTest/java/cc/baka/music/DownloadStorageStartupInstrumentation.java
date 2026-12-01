package cc.baka.music;

import android.app.Activity;
import android.app.Instrumentation;
import android.os.Build;
import android.os.Bundle;
import android.os.Environment;
import com.ryanheise.audioservice.AudioServicePlugin;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import java.util.Map;

/** Run in a fresh test process: create the production playback engine without an Activity. */
public final class DownloadStorageStartupInstrumentation extends Instrumentation {
    @Override public void onCreate(Bundle arguments) {
        super.onCreate(arguments);
        start();
    }

    @Override public void onStart() {
        Bundle result = new Bundle();
        try {
            runOnMainSync(() -> {
                FlutterEngine engine = AudioServicePlugin.getFlutterEngine(getTargetContext());
                DownloadStoragePlugin plugin = (DownloadStoragePlugin)
                        engine.getPlugins().get(DownloadStoragePlugin.class);
                if (plugin == null) throw new AssertionError("storage_plugin_missing_before_activity");
                final boolean[] replied = {false};
                plugin.onMethodCall(new MethodCall("downloadStorageInfo", null), new MethodChannel.Result() {
                    @Override public void success(Object value) {
                        Map<?, ?> info = (Map<?, ?>) value;
                        String music = Environment.getExternalStoragePublicDirectory(
                                Environment.DIRECTORY_MUSIC).getAbsolutePath();
                        if (!music.equals(info.get("music")) ||
                                !Integer.valueOf(Build.VERSION.SDK_INT).equals(info.get("sdk"))) {
                            throw new AssertionError("wrong_storage_metadata");
                        }
                        replied[0] = true;
                    }
                    @Override public void error(String code, String message, Object details) {
                        throw new AssertionError(code);
                    }
                    @Override public void notImplemented() {
                        throw new AssertionError("storage_method_missing_before_activity");
                    }
                });
                if (!replied[0]) throw new AssertionError("storage_metadata_not_returned");
            });
            result.putString("result", "storage_metadata_available_without_activity");
            finish(Activity.RESULT_OK, result);
        } catch (Throwable error) {
            result.putString("error", error.toString());
            finish(Activity.RESULT_CANCELED, result);
        }
    }
}
