import 'dart:async';

import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/collection_sort_preferences.dart';
import 'package:baka_music/services/plugin_discovery.dart';
import 'package:baka_music/services/workspace_service.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/local_collection_setup.dart';

Future<void> _waitFor(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 200 && !ready(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(ready(), isTrue, reason: 'collection operation must complete');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RustBridge bridge;
  late WorkspaceService policy;
  late Map<String, dynamic> permit;
  late String platform;

  setUpAll(() async {
    await initializeLocalCollectionPlayer();
    bridge = RustBridge.instance;
    policy = WorkspaceService.native(bridge);
    addTearDown(policy.dispose);
    await policy.restore();
    await policy.unlock(confirmed: true);
    await policy.switchMode(WorkspaceMode.online);
    final originalProvider = bridge.pluginPermitProvider;
    bridge.pluginPermitProvider = () async =>
        (await policy.acquire(WorkspaceNetworkCapability.plugin))
            .toNativeToken();
    addTearDown(() => bridge.pluginPermitProvider = originalProvider);
    await bridge.importPlugin('sort-race.js', '''
// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.sort-race',name:'Sort race',author:'Tests',sourceId:'fixture.v1',version:'1.0.0',capabilities:['collections.members']},handlers:{collections:{members:async r=>{
 const page=r.cursor===null?1:2;return {nextCursor:page>=2?null:'second',items:Array.from({length:30},(_,i)=>({id:(page-1)*30+i,title:'Song '+String((page-1)*30+i).padStart(2,'0'),artist:'Fixture'}))};
}}}};
''');
    platform = bridge.pluginCatalog.last.id;
    permit = (await policy.acquire(WorkspaceNetworkCapability.plugin))
        .toNativeToken();
  });

  for (final (firstSort, lastSort, reopenWhilePending) in [
    ('title', 'default', false),
    ('title', 'reverse', false),
    ('artist', 'custom', false),
    ('artist', 'title', false),
    ('title', 'reverse', true),
  ]) {
    testWidgets('late $firstSort pagination preserves $lastSort selection '
        '(reopen=$reopenWhilePending)', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final release = Completer<void>();
      final waiting = Completer<void>();
      var delayNextRequest = false;
      final originalProvider = bridge.pluginPermitProvider;
      bridge.pluginPermitProvider = () async {
        if (delayNextRequest) {
          delayNextRequest = false;
          waiting.complete();
          await release.future;
        }
        return permit;
      };
      addTearDown(() {
        if (!release.isCompleted) release.complete();
        bridge.pluginPermitProvider = originalProvider;
      });
      final entity = MusicEntity(
        providerId: platform,
        kind: SearchKind.sheet,
        raw: const {'id': 'sort-race', 'title': 'Paginated playlist'},
      );
      final key = collectionSortKey(
        local: false,
        ownerId: platform,
        kind: entity.kind,
        id: entity.id!,
      );
      CollectionView view() =>
          tester.widget<CollectionView>(find.byType(CollectionView));
      Future<void> open() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          MaterialApp(home: CollectionPage(entity: entity)),
        );
        await _waitFor(tester, () => view().loadedCount >= 30);
      }

      await open();
      expect(view().loadedCount, 30);
      delayNextRequest = true;
      var firstSelectionFinished = false;
      final firstSelection =
          (view().onSort! as dynamic)(firstSort) as Future<void>;
      unawaited(firstSelection.then((_) => firstSelectionFinished = true));
      await _waitFor(tester, () => waiting.isCompleted);
      expect(view().loadedCount, 30);
      if (reopenWhilePending) await open();
      view().onSort!(lastSort);
      await tester.pump();
      expect(view().sort, lastSort);
      expect(preferences.getString(key), lastSort);

      release.complete();
      await _waitFor(
        tester,
        () =>
            firstSelectionFinished &&
            (reopenWhilePending || view().loadedCount == 60),
      );
      await preferences.reload();
      expect(
        preferences.getString(key),
        lastSort,
        reason: 'A late page must not overwrite the newest saved selection',
      );
      await open();
      expect(view().sort, lastSort);
      await _waitFor(
        tester,
        () => find.byType(CircularProgressIndicator).evaluate().isEmpty,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    });
  }
}
