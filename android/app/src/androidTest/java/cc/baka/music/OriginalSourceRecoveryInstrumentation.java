package cc.baka.music;

import android.app.Activity;
import android.app.Instrumentation;
import android.content.Intent;
import android.content.UriPermission;
import android.net.Uri;
import android.os.Bundle;
import android.os.Process;
import android.provider.DocumentsContract;

/** Device-only fixture grant release. Never packaged in the application APK. */
public final class OriginalSourceRecoveryInstrumentation extends Instrumentation {
    private Bundle arguments;

    @Override
    public void onCreate(Bundle arguments) {
        super.onCreate(arguments);
        this.arguments = arguments;
        start();
    }

    @Override
    public void onStart() {
        Bundle result = new Bundle();
        try {
            // This destructive test step is restricted to an isolated Android user
            // and one explicit fixture tree; never release a listener's own grant.
            require(Process.myUid() / 100000 != 0, "isolated_user_required");
            require("cc.baka.music".equals(getTargetContext().getPackageName()), "wrong_target");
            String operation = arguments == null ? "" : arguments.getString("operation", "");
            require("release".equals(operation) || "verifyDenied".equals(operation), "explicit_operation_required");
            Uri tree = Uri.parse(arguments.getString("treeUri", ""));
            require("content".equals(tree.getScheme()) &&
                    "com.android.externalstorage.documents".equals(tree.getAuthority()) &&
                    DocumentsContract.isTreeUri(tree) &&
                    "primary:Download/BakaP0SafRecoveryValidation".equals(DocumentsContract.getTreeDocumentId(tree)),
                    "fixture_tree_required");
            var resolver = getTargetContext().getContentResolver();
            if ("verifyDenied".equals(operation)) {
                require(getTargetContext().checkUriPermission(tree, Process.myPid(), Process.myUid(),
                        Intent.FLAG_GRANT_READ_URI_PERMISSION) == android.content.pm.PackageManager.PERMISSION_DENIED,
                        "system_read_grant_still_present");
                assertDenied(tree);
                assertDenied(DocumentsContract.buildDocumentUriUsingTree(tree,
                        "primary:Download/BakaP0SafRecoveryValidation/Album/original-one.wav"));
                result.putString("result", "root_and_child_reads_denied");
                finish(Activity.RESULT_OK, result);
                return;
            }
            OriginalTreeReadAccess.requireRead(getTargetContext(), tree);
            OriginalTreeReadAccess.requireRead(getTargetContext(), DocumentsContract.buildDocumentUriUsingTree(tree,
                    "primary:Download/BakaP0SafRecoveryValidation/Album/original-one.wav"));
            int flags = 0;
            for (UriPermission permission : resolver.getPersistedUriPermissions()) {
                if (!tree.equals(permission.getUri())) continue;
                if (permission.isReadPermission()) flags |= Intent.FLAG_GRANT_READ_URI_PERMISSION;
                if (permission.isWritePermission()) flags |= Intent.FLAG_GRANT_WRITE_URI_PERMISSION;
            }
            require((flags & Intent.FLAG_GRANT_READ_URI_PERMISSION) != 0, "persisted_read_grant_required");
            resolver.releasePersistableUriPermission(tree, flags);
            for (UriPermission permission : resolver.getPersistedUriPermissions()) {
                require(!tree.equals(permission.getUri()), "fixture_grant_still_persisted");
            }
            result.putInt("readPermissionAfterRelease", getTargetContext().checkUriPermission(tree,
                    Process.myPid(), Process.myUid(), Intent.FLAG_GRANT_READ_URI_PERMISSION));
            result.putString("result", "fixture_persisted_grant_released");
            result.putString("next", "force_stop_then_cold_start_to_remove_temporary_grants");
            finish(Activity.RESULT_OK, result);
        } catch (Exception | AssertionError error) {
            result.putString("failure", error.getMessage());
            finish(Activity.RESULT_CANCELED, result);
        }
    }

    private void assertDenied(Uri uri) {
        try {
            OriginalTreeReadAccess.requireRead(getTargetContext(), uri);
        } catch (SecurityException expected) {
            return;
        }
        throw new AssertionError("ungranted_tree_read_accepted");
    }

    private static void require(boolean condition, String message) {
        if (!condition) throw new AssertionError(message);
    }
}
