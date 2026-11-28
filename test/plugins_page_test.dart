import 'dart:convert';
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/features/plugins/plugins_page.dart';
import 'package:baka_music/l10n/strings.dart';

String _package(String id, String name, String kind) {
  final source = kind == 'provider' ? "sourceId:'qq.v1'" : "sources:['qq.v1']";
  final caps = kind == 'provider'
      ? "['search','media.prepare','media.resolve']"
      : "['media.resolve']";
  final handlers = kind == 'provider'
      ? "{search:()=>({items:[],nextCursor:null}),media:{prepare:r=>r,resolve:()=>({url:'https://example.test/owner'})}}"
      : "{media:{resolve:()=>({url:'https://example.test/resolver'})}}";
  return "// @baka-provider 2\nmodule.exports={manifest:{apiVersion:2,kind:'$kind',id:'$id',name:'$name',author:'Baka',version:'1.2.0',description:'Fixture details',$source,capabilities:$caps},handlers:$handlers};";
}

Future<void> _waitMutation(WidgetTester tester) async {
  for (var i = 0; i < 150; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 30));
    if (!RustBridge.instance.pluginMutationInProgress) break;
  }
  expect(RustBridge.instance.pluginMutationInProgress, isFalse);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await RustBridge.ensure({});
  });

  testWidgets('plugin tabs and resolver logos distinguish LX from V2', (
    tester,
  ) async {
    final bridge = RustBridge.instance;
    await tester.runAsync(() async {
      for (final series in ['qq', 'wy', 'kg', 'kw', 'mg']) {
        await bridge.importPlugin(
          '$series.js',
          _package(
            'cc.baka.$series',
            'Music $series',
            'provider',
          ).replaceFirst("sourceId:'qq.v1'", "sourceId:'$series.v1'"),
        );
      }
      await bridge.importPlugin(
        'lx-resolver.js',
        _package('test.lx.resolver', 'LX resolver', 'resolver').replaceFirst(
          "description:'Fixture details',",
          "description:'Fixture details',conversion:{format:'lx-to-v2',originalVersion:'1.0.0'},",
        ),
      );
      await bridge.importPlugin(
        'v2-resolver.js',
        _package('test.v2.resolver', 'V2 resolver', 'resolver').replaceFirst(
          "sources:['qq.v1']",
          "sources:['qq.v1','wy.v1','kg.v1','kw.v1','mg.v1','am.v1','bilibili.v1','tx.v1']",
        ),
      );
    });
    addTearDown(
      () => bridge.removePlugins([
        for (final series in ['qq', 'wy', 'kg', 'kw', 'mg']) 'cc.baka.$series',
        'test.lx.resolver',
        'test.v2.resolver',
      ]),
    );
    tester.view.physicalSize = const Size(430, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MiuixSystemTheme(child: MaterialApp(home: PluginsPage())),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('plugin-logo-cc.baka.qq')),
      findsOneWidget,
    );

    expect(
      find.byKey(const ValueKey('plugin-tab-provider-icon')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('plugin-tab-resolver-icon')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Icon>(find.byKey(const ValueKey('plugin-tab-provider-icon')))
          .icon,
      Icons.extension_rounded,
    );
    expect(
      tester
          .widget<Icon>(find.byKey(const ValueKey('plugin-tab-resolver-icon')))
          .icon,
      Icons.graphic_eq_rounded,
    );
    await tester.tap(find.text('解析插件 2'));
    await tester.pumpAndSettle();
    expect(find.text('QQ · WY · KG · KW · MG'), findsOneWidget);
    expect(find.textContaining('AM'), findsNothing);
    expect(find.textContaining('BILIBILI'), findsNothing);
    for (final (id, icon) in [
      ('test.lx.resolver', Icons.graphic_eq_rounded),
      ('test.v2.resolver', Icons.extension_rounded),
    ]) {
      final logo = find.descendant(
        of: find.byKey(ValueKey('plugin-logo-$id')),
        matching: find.byType(Icon),
      );
      expect(tester.widget<Icon>(logo).icon, icon);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('English icon tabs fit double-digit counts at width 320', (
    tester,
  ) async {
    final bridge = RustBridge.instance;
    final ids = <String>[];
    addTearDown(() => bridge.removePlugins(ids));
    await tester.runAsync(() async {
      for (final kind in ['provider', 'resolver']) {
        for (var i = 0; i < 10; i++) {
          final id = 'test.english-$kind-$i';
          ids.add(id);
          await bridge.importPlugin('$id.js', _package(id, 'Plugin $i', kind));
        }
      }
    });
    final previousLanguage = activeLanguage;
    activeLanguage = 'en';
    addTearDown(() => activeLanguage = previousLanguage);
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MiuixSystemTheme(child: MaterialApp(home: PluginsPage())),
    );
    await tester.pumpAndSettle();
    expect(find.text('Music providers 10'), findsOneWidget);
    expect(find.text('Resolvers 10'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Resolvers 10'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('plugin-logo-test.english-resolver-0')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  for (final width in [320.0, 900.0]) {
    testWidgets(
      'current migration menu filters targets and cancels safely at $width',
      (tester) async {
        final bridge = RustBridge.instance;
        final ids = [
          'test.move-from',
          'test.move-to',
          'test.move-disabled',
          'test.move-other',
          'test.move-resolver',
        ];
        await tester.runAsync(() async {
          for (final (id, name) in [
            (ids[0], 'Source'),
            (ids[1], 'Destination'),
            (ids[2], 'Disabled'),
            (ids[3], 'Other platform'),
          ]) {
            await bridge.importPlugin(
              '$id.js',
              _package(id, name, 'provider').replaceAll(
                "sourceId:'qq.v1'",
                "sourceId:'${id == ids[3] ? 'wy.v1' : 'qq.v1'}'",
              ),
            );
          }
          await bridge.importPlugin(
            'resolver.js',
            _package(ids.last, 'Resolver', 'resolver'),
          );
          await bridge.setPluginEnabled(ids[0], false);
          await bridge.setPluginEnabled(ids[2], false);
        });
        addTearDown(() => bridge.removePlugins(ids));
        tester.view.physicalSize = Size(width, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          const MiuixSystemTheme(child: MaterialApp(home: PluginsPage())),
        );
        await tester.pumpAndSettle();
        final before = bridge.installedPlugins;
        final prefs = await SharedPreferences.getInstance();
        final registry = prefs.getString('plugins.registry.v2');
        final menu = find.descendant(
          of: find.byKey(ValueKey<String?>(ids[0])),
          matching: find.byTooltip('插件选项'),
        );
        Future<void> openMigration() async {
          await tester.scrollUntilVisible(
            menu,
            160,
            scrollable: find
                .descendant(
                  of: find.byKey(const ValueKey('plugin-list')),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          await tester.ensureVisible(menu);
          await tester.pumpAndSettle();
          await tester.tap(menu);
          await tester.pumpAndSettle();
          await tester.tap(find.text('迁移数据'));
          await tester.pumpAndSettle();
        }

        await openMigration();
        expect(find.text('选择目标插件'), findsOneWidget);
        expect(
          find.byKey(ValueKey('plugin-migrate-target-${ids[1]}')),
          findsOneWidget,
        );
        for (final id in [ids[0], ids[2], ids[3], ids[4]]) {
          expect(
            find.byKey(ValueKey('plugin-migrate-target-$id')),
            findsNothing,
          );
        }
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await openMigration();
        await tester.tap(
          find.byKey(ValueKey('plugin-migrate-target-${ids[1]}')),
        );
        await tester.pumpAndSettle();
        expect(find.text('迁移到 Destination？'), findsOneWidget);
        expect(find.textContaining('两个插件都会保留'), findsOneWidget);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(bridge.installedPlugins, before);
        expect(prefs.getString('plugins.registry.v2'), registry);
        expect(prefs.containsKey('plugins.dataMigration.pending.v2'), isFalse);
        // No menu/picker barrier may swallow the next real page interaction.
        await tester.tap(find.text('解析插件 1'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('插件选项'));
        await tester.pumpAndSettle();
        expect(find.text('迁移数据'), findsNothing);
        await tester.tap(find.text('插件信息'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('音乐插件 4'));
        await tester.pumpAndSettle();
        await openMigration();
        await tester.tap(
          find.byKey(ValueKey('plugin-migrate-target-${ids[1]}')),
        );
        await tester.pumpAndSettle();
        // The target may change after the picker; execution must revalidate it.
        await tester.runAsync(() => bridge.setPluginEnabled(ids[1], false));
        await tester.pumpAndSettle();
        await tester.tap(find.text('确认迁移'));
        await _waitMutation(tester);
        expect(find.textContaining('请选择同平台的其他音乐插件，并启用目标插件。'), findsOneWidget);
        expect(prefs.containsKey('plugins.dataMigration.pending.v2'), isFalse);
        await openMigration();
        expect(find.textContaining('请先添加并启用同平台的其他音乐插件'), findsOneWidget);
        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }
  for (final width in [320.0, 900.0]) {
    testWidgets(
      'more opens resolver picker and releases every overlay at $width',
      (tester) async {
        final bridge = RustBridge.instance;
        final providerId = width == 320 ? 'cc.baka.qq' : 'cc.baka.soda';
        final protocol = width == 320 ? 'qq.v1' : 'soda.media.v2';
        await tester.runAsync(() async {
          await bridge.importPlugin(
            'owner.js',
            _package(
              providerId,
              'Owner',
              'provider',
            ).replaceAll('qq.v1', protocol),
          );
          await bridge.importPlugin(
            'resolver.js',
            _package(
              'test.picker',
              'Playback choice',
              'resolver',
            ).replaceAll('qq.v1', protocol),
          );
        });
        addTearDown(() => bridge.removePlugins([providerId, 'test.picker']));
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          const MiuixSystemTheme(child: MaterialApp(home: PluginsPage())),
        );
        await tester.pumpAndSettle();
        for (final choice in ['Playback choice', '使用插件自带音源']) {
          await tester.tap(find.byTooltip('插件选项'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('选择解析方式'));
          await tester.pumpAndSettle();
          expect(find.text('选择解析方式'), findsOneWidget);
          expect(find.text(width == 320 ? 'QQ' : 'SODA'), findsOneWidget);
          await tester.tap(find.text(choice).last);
          await _waitMutation(tester);
          expect(
            bridge.resolverFor(providerId)?.id,
            choice == 'Playback choice' ? 'test.picker' : null,
          );
          expect(find.text('选择解析方式'), findsNothing);
          // A leaked menu/sheet barrier prevents this real page interaction.
          await tester.tap(find.text('解析插件 1'));
          await tester.pumpAndSettle();
          expect(find.text('Playback choice'), findsOneWidget);
          await tester.tap(find.text('音乐插件 1'));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.byTooltip('插件选项'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('选择解析方式'));
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('plugin-resolver-$providerId')));
        await tester.pumpAndSettle();
        expect(find.text('Playback choice'), findsOneWidget);
        await tester.tapAt(const Offset(10, 100));
        await tester.pumpAndSettle();
        expect(find.text('选择解析方式'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
  for (final width in [320.0, 900.0]) {
    testWidgets('plugin empty state and import controls fit width $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        const MiuixSystemTheme(child: MaterialApp(home: PluginsPage())),
      );
      await tester.pumpAndSettle();
      expect(find.text('插件管理'), findsOneWidget);
      expect(find.text('添加插件'), findsNothing);
      expect(find.byTooltip('添加插件'), findsOneWidget);
      expect(find.text('还没有音乐插件'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('添加插件'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('plugin-import-input')), findsOneWidget);
      expect(find.byKey(const ValueKey('plugin-import-kind')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('plugin-import-submit')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets(
    'disabled providers and resolvers preserve metadata while switches remain independent',
    (tester) async {
      final bridge = RustBridge.instance;
      await tester.runAsync(() async {
        await bridge.importPlugin(
          'provider.js',
          _package('cc.baka.qq', 'Metadata Provider', 'provider'),
        );
        await bridge.importPlugin(
          'other.js',
          _package('test.other', 'Metadata Other', 'provider'),
        );
        await bridge.importPlugin(
          'resolver.js',
          _package('test.resolver', 'Metadata Resolver', 'resolver'),
        );
        await bridge.setPluginEnabled('cc.baka.qq', false);
        await bridge.setPluginEnabled('test.resolver', false);
      });
      addTearDown(
        () =>
            bridge.removePlugins(['cc.baka.qq', 'test.other', 'test.resolver']),
      );
      tester.view.physicalSize = const Size(430, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        const MiuixSystemTheme(child: MaterialApp(home: PluginsPage())),
      );
      await tester.pumpAndSettle();
      expect(find.text('Metadata Provider'), findsOneWidget);
      expect(find.text('1.2.0 · Baka · 已停用'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(
        tester
            .widget<Switch>(
              find.byKey(const ValueKey('plugin-switch-test.other')),
            )
            .onChanged,
        isNotNull,
      );
      await tester.tap(find.text('解析插件 1'));
      await tester.pumpAndSettle();
      expect(find.text('Metadata Resolver'), findsOneWidget);
      expect(find.text('Fixture details'), findsOneWidget);
      await tester.tap(find.byTooltip('插件选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('插件信息'));
      await tester.pumpAndSettle();
      expect(find.textContaining('解析插件'), findsWidgets);
      expect(find.textContaining('版本：1.2.0'), findsOneWidget);
      expect(find.textContaining('作者：Baka'), findsOneWidget);
      expect(find.textContaining('支持来源：QQ'), findsOneWidget);
      expect(find.textContaining('qq.v1'), findsNothing);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      final before = tester.getTopLeft(find.text('1.2.0 · Baka · 已停用'));
      await tester.tap(
        find.byKey(const ValueKey('plugin-switch-test.resolver')),
      );
      await _waitMutation(tester);
      expect(bridge.pluginFor('test.resolver')?.id, 'test.resolver');
      expect(bridge.resolverBindings, isEmpty);
      expect(tester.getTopLeft(find.text('1.2.0 · Baka · 已启用')), before);
      expect(tester.takeException(), isNull);
    },
  );
  for (final width in [320.0, 900.0]) {
    testWidgets(
      'resolver switches remain independent and binding belongs to provider at $width',
      (tester) async {
        final bridge = RustBridge.instance;
        await tester.runAsync(() async {
          await bridge.importPlugin(
            'provider.js',
            _package('cc.baka.qq', 'Owner', 'provider'),
          );
          await bridge.importPlugin(
            'internal.js',
            _package('lyra.mesh.qq', 'Internal', 'provider'),
          );
          await bridge.importPlugin(
            'first.js',
            _package('test.first', 'First resolver', 'resolver'),
          );
          await bridge.importPlugin(
            'second.js',
            _package('test.second', 'Second resolver', 'resolver'),
          );
          await bridge.bindResolver('cc.baka.qq', 'test.first');
        });
        addTearDown(
          () => bridge.removePlugins([
            'cc.baka.qq',
            'lyra.mesh.qq',
            'test.first',
            'test.second',
          ]),
        );
        tester.view.physicalSize = Size(width, 1100);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          const MiuixSystemTheme(child: MaterialApp(home: PluginsPage())),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('plugin-resolver-cc.baka.qq')),
          findsOneWidget,
        );
        expect(bridge.resolverFor('cc.baka.qq')?.id, 'test.first');
        await tester.tap(find.text('解析插件 2'));
        await tester.pumpAndSettle();
        Switch control(String id) =>
            tester.widget<Switch>(find.byKey(ValueKey('plugin-switch-$id')));
        expect(control('test.first').value, isTrue);
        expect(control('test.second').value, isTrue);
        await tester.tap(
          find.byKey(const ValueKey('plugin-switch-test.second')),
        );
        await _waitMutation(tester);
        expect(control('test.first').value, isTrue);
        expect(control('test.second').value, isFalse);
        expect(bridge.resolverFor('cc.baka.qq')?.id, 'test.first');
        await tester.tap(
          find.byKey(const ValueKey('plugin-switch-test.first')),
        );
        await _waitMutation(tester);
        expect(bridge.resolverBindings, isEmpty);
        expect(control('test.first').onChanged, isNotNull);
        expect(tester.takeException(), isNull);
      },
    );
  }
  for (final width in [320.0, 900.0]) {
    testWidgets(
      'legacy upgrade retains stopped card and asks for explicit target at $width',
      (tester) async {
        final bridge = RustBridge.instance;
        await tester.runAsync(() async {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(
            'plugins.sources.v1',
            jsonEncode([
              {
                'platform': 'old-ui-install',
                'name': 'Original.js',
                'kind': 'musicfree',
                'source': "module.exports={platform:'Old QQ'}",
                'metadata': jsonEncode({'platform': 'QQ音乐', 'name': 'Old QQ'}),
              },
            ]),
          );
          await bridge.restorePlugins();
        });
        addTearDown(() async {
          if (bridge.legacyPlugins.any(
            (item) => item['id'] == 'old-ui-install',
          )) {
            await bridge.removeLegacyPlugin('old-ui-install');
          }
          await bridge.removePlugins(['test.ui-upgrade']);
        });
        tester.view.physicalSize = Size(width, 1200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          const MiuixSystemTheme(child: MaterialApp(home: PluginsPage())),
        );
        await tester.pumpAndSettle();
        expect(bridge.startupPluginError, isNull);
        final upgrade = find.byKey(
          const ValueKey('plugin-upgrade-old-ui-install'),
        );
        await tester.ensureVisible(upgrade);
        await tester.pumpAndSettle();
        final control = tester.widget<Switch>(
          find.byKey(const ValueKey('plugin-switch-old-ui-install')),
        );
        expect(control.value, isFalse);
        expect(control.onChanged, isNull);
        await tester.tap(upgrade);
        await tester.pumpAndSettle();
        expect(find.text('先添加新版插件'), findsOneWidget);
        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();
        await tester.runAsync(
          () => bridge.importPlugin(
            'new.js',
            _package('test.ui-upgrade', 'New QQ', 'provider'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(upgrade);
        await tester.pumpAndSettle();
        await tester.tap(upgrade);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('plugin-upgrade-target-test.ui-upgrade')),
        );
        await tester.pumpAndSettle();
        expect(find.text('迁移到 New QQ？'), findsOneWidget);
        expect(bridge.legacyPlugins, hasLength(1));
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(bridge.legacyPlugins, hasLength(1));
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('shared old and new IDs retain separate cards and metadata', (
    tester,
  ) async {
    final bridge = RustBridge.instance;
    await tester.runAsync(() async {
      await bridge.importPlugin(
        'same.js',
        _package('test.ui-same', 'New installation', 'provider'),
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'plugins.sources.v1',
        jsonEncode([
          {
            'platform': 'test.ui-same',
            'name': 'Old installation',
            'kind': 'musicfree',
            'source': 'old',
          },
          {
            'platform': 'test.ui-nameless',
            'kind': 'musicfree',
            'source': 'old nameless',
          },
        ]),
      );
      await bridge.restorePlugins();
    });
    addTearDown(() async {
      await bridge.removeLegacyPlugin('test.ui-same');
      await bridge.removeLegacyPlugin('test.ui-nameless');
      await bridge.removePlugin('test.ui-same');
    });
    tester.view.physicalSize = const Size(430, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MiuixSystemTheme(child: MaterialApp(home: PluginsPage())),
    );
    await tester.pumpAndSettle();
    expect(find.text('New installation'), findsOneWidget);
    expect(find.text('Old installation'), findsOneWidget);
    expect(find.text('音乐插件'), findsWidgets);
    expect(find.textContaining('test.ui-nameless'), findsNothing);
    await tester.tap(
      find.byKey(const ValueKey('plugin-upgrade-test.ui-nameless')),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('请选择与“音乐插件”对应'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('plugin-upgrade-target-test.ui-same')),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('将“音乐插件”的'), findsOneWidget);
    expect(find.textContaining('test.ui-nameless'), findsNothing);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('unfinished migration keeps its original replacement target', (
    tester,
  ) async {
    final bridge = RustBridge.instance;
    await tester.runAsync(() async {
      await bridge.importPlugin(
        'locked.js',
        _package('test.ui-locked', 'Locked successor', 'provider'),
      );
      await bridge.importPlugin(
        'other.js',
        _package('test.ui-alternate', 'Other successor', 'provider'),
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'plugins.sources.v1',
        jsonEncode([
          {
            'platform': 'old-locked-ui',
            'name': 'Old provider',
            'kind': 'musicfree',
            'source': 'old',
          },
        ]),
      );
      await prefs.setString(
        'plugins.replacements.v2',
        jsonEncode({
          'old-locked-ui': {'id': 'test.ui-locked', 'name': 'Locked successor'},
        }),
      );
      await bridge.restorePlugins();
    });
    addTearDown(() async {
      await bridge.removeLegacyPlugin('old-locked-ui');
      await bridge.removePlugins(['test.ui-locked', 'test.ui-alternate']);
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('plugins.replacements.v2');
    });
    tester.view.physicalSize = const Size(430, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MiuixSystemTheme(child: MaterialApp(home: PluginsPage())),
    );
    await tester.pumpAndSettle();
    final upgrade = find.byKey(const ValueKey('plugin-upgrade-old-locked-ui'));
    await tester.ensureVisible(upgrade);
    await tester.pumpAndSettle();
    await tester.tap(upgrade);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('plugin-upgrade-target-test.ui-locked')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('plugin-upgrade-target-test.ui-alternate')),
      findsNothing,
    );
    Navigator.of(tester.element(find.byType(SimpleDialog))).pop();
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await bridge.importPlugin(
        'locked.js',
        _package('test.ui-locked', 'Renamed successor', 'provider'),
        expectedId: 'test.ui-locked',
      );
      await bridge.setPluginEnabled('test.ui-locked', false);
    });
    await tester.pumpAndSettle();
    await tester.ensureVisible(upgrade);
    await tester.pumpAndSettle();
    await tester.tap(upgrade);
    await tester.pumpAndSettle();
    expect(find.textContaining('请重新添加并启用“Renamed successor”'), findsOneWidget);
    expect(find.byType(SimpleDialog), findsNothing);
    expect(bridge.legacyPlugins.single['id'], 'old-locked-ui');
    expect(tester.takeException(), isNull);
  });

  testWidgets('legacy LX upgrade failure preserves the stopped installation', (
    tester,
  ) async {
    final bridge = RustBridge.instance;
    await tester.runAsync(() async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'plugins.sources.v1',
        jsonEncode([
          {
            'platform': 'old-lx-ui',
            'name': 'Old LX',
            'kind': 'lx',
            'source': 'this is not a valid LX script',
          },
        ]),
      );
      await bridge.restorePlugins();
    });
    addTearDown(() async {
      if (bridge.legacyPlugins.any((item) => item['id'] == 'old-lx-ui')) {
        await bridge.removeLegacyPlugin('old-lx-ui');
      }
    });
    tester.view.physicalSize = const Size(430, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MiuixSystemTheme(child: MaterialApp(home: PluginsPage())),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('解析插件 1'));
    await tester.pumpAndSettle();
    expect(find.text('Old LX'), findsOneWidget);
    expect(find.text('自动升级LX解析'), findsOneWidget);
    expect(find.text('迁移到新版'), findsNothing);
    await tester.tap(find.text('自动升级LX解析'));
    await _waitMutation(tester);
    expect(bridge.legacyPlugins.single['id'], 'old-lx-ui');
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getString('plugins.sources.v1'),
      contains('this is not a valid LX script'),
    );
    expect(find.text('Old LX'), findsOneWidget);
    expect(
      tester
          .widget<Switch>(find.byKey(const ValueKey('plugin-switch-old-lx-ui')))
          .onChanged,
      isNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('legacy file imports fail without offering old execution modes', (
    tester,
  ) async {
    final directory = await tester.runAsync(
      () => Directory.systemTemp.createTemp('plugin-legacy-ui-'),
    );
    final file = File('${directory!.path}/old.js');
    await tester.runAsync(
      () => file.writeAsString("module.exports={platform:'Old'}"),
    );
    addTearDown(() => directory.delete(recursive: true));
    await tester.pumpWidget(
      const MiuixSystemTheme(child: MaterialApp(home: PluginsPage())),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('添加插件'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    expect(fields, findsOneWidget);
    await tester.enterText(fields, file.path);
    await tester.tap(find.text('导入插件'));
    for (var i = 0; i < 100; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 30));
      if (find.text('请选择插件类型后重新导入。').evaluate().isNotEmpty) {
        break;
      }
    }
    expect(find.text('请选择插件类型后重新导入。'), findsOneWidget);
    expect(tester.widget<TextField>(fields).controller!.text, file.path);
    expect(find.widgetWithText(OutlinedButton, '普通插件'), findsNothing);
    expect(find.widgetWithText(OutlinedButton, 'LX 音源'), findsNothing);
    expect(RustBridge.instance.pluginCatalog, isEmpty);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'short plugin import retains file path through IME rotation and submits once',
    (tester) async {
      tester.view.physicalSize = const Size(568, 320);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const platform = 'Landscape imported with a long name for rotations';
      final code = _package('test.rotation', platform, 'provider');
      final directory = await tester.runAsync(
        () => Directory.systemTemp.createTemp('plugin-rotation-ui-'),
      );
      final file = File('${directory!.path}/landscape-import.js');
      await tester.runAsync(() => file.writeAsString(code));
      addTearDown(() => directory.delete(recursive: true));
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(1.6),
                padding: EdgeInsets.fromLTRB(
                  44,
                  0,
                  0,
                  MediaQuery.viewInsetsOf(context).bottom > 0 ? 0 : 21,
                ),
                viewPadding: const EdgeInsets.fromLTRB(44, 0, 0, 21),
              ),
              child: child!,
            ),
            home: const PluginsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final state = tester.state(find.byType(PluginsPage));
      await tester.tap(find.byTooltip('添加插件'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, file.path);
      final input = tester
          .widget<TextField>(find.byType(TextField).first)
          .controller;
      tester.view.viewInsets = const FakeViewPadding(bottom: 160);
      for (final size in [const Size(390, 844), const Size(844, 390)]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(tester.state(find.byType(PluginsPage)), same(state));
        expect(input!.text, file.path);
        expect(tester.takeException(), isNull);
      }
      await tester.ensureVisible(find.text('导入插件'));
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(find.text('导入插件')).dy,
        lessThanOrEqualTo(230),
      );
      await tester.tap(find.text('导入插件'));
      final deadline = Stopwatch()..start();
      while (deadline.elapsed < const Duration(seconds: 3)) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
        if (RustBridge.instance.pluginCatalog.any(
          (plugin) => plugin.displayName == platform,
        )) {
          break;
        }
      }
      await tester.pumpAndSettle();
      final bridge = RustBridge.instance;
      final plugin = bridge.pluginCatalog.singleWhere(
        (p) => p.displayName == platform,
      );
      addTearDown(() => bridge.removePlugin(plugin.id));
      expect(find.byType(TextField), findsNothing);
      final scroll = find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text(platform),
        140,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text(platform)).dx,
        greaterThanOrEqualTo(44),
      );
      final menu = find.byTooltip('插件选项');
      await tester.scrollUntilVisible(menu, 100, scrollable: scroll);
      await tester.pumpAndSettle();
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('插件信息'));
      await tester.pumpAndSettle();
      expect(find.text('关闭').hitTestable(), findsOneWidget);
      expect(tester.getBottomLeft(find.text('关闭')).dy, lessThanOrEqualTo(230));
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
