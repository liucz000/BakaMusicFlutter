import 'dart:io';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/android_local_music_runtime.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'local entry attaches to legacy production engine without switching modes',
    () async {
      SharedPreferences.setMockInitialValues({});
      final support = await Directory.systemTemp.createTemp(
        'baka-legacy-local-',
      );
      addTearDown(() => support.delete(recursive: true));
      final bridge = await RustBridge.ensure({});
      // Preserve the guard: a local page is not a new core-only startup.
      await expectLater(RustBridge.ensureCore(), throwsStateError);
      final session = await AndroidLocalMusicRuntime.openLibrary(support);
      addTearDown(() async {
        await session.close();
        session.dispose();
      });
      expect(RustBridge.instance, same(bridge));
      expect(await session.library.sourcePage(), isEmpty);
      expect(
        await File('${support.path}/local_library/local_library.db').exists(),
        isTrue,
      );
      await expectLater(RustBridge.ensureCore(), throwsStateError);
    },
  );
}
