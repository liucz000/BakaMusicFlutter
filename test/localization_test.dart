import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:baka_music/features/settings/appearance_preferences.dart';
import 'package:baka_music/features/mv/mv_labels.dart';
import 'package:baka_music/l10n/app_locale.dart';
import 'package:baka_music/l10n/catalog.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:baka_music/services/media_notification.dart';
import 'package:baka_music/widgets/track_identity_menu.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Calls extends RecursiveAstVisitor<void> {
  final keys = <String>[];
  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name == 'tr' &&
        node.argumentList.arguments.isNotEmpty) {
      final key = node.argumentList.arguments.first.argumentExpression;
      _collect(key);
    }
    super.visitMethodInvocation(node);
  }

  void _collect(Expression expression) {
    if (expression is SimpleStringLiteral) {
      keys.add(expression.value);
    } else if (expression is ConditionalExpression) {
      _collect(expression.thenExpression);
      _collect(expression.elseExpression);
    } else if (expression is SwitchExpression) {
      for (final branch in expression.cases) {
        _collect(branch.expression);
      }
    } else if (expression is ParenthesizedExpression) {
      _collect(expression.expression);
    }
  }
}

class _RetainedLabel extends StatefulWidget {
  const _RetainedLabel();
  @override
  State<_RetainedLabel> createState() => _RetainedLabelState();
}

class _RetainedLabelState extends State<_RetainedLabel> {
  int count = 0;
  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return TextButton(
      onPressed: () => setState(() => count++),
      child: Text('${tr('设置')} $count'),
    );
  }
}

Widget _app(Widget child, {TargetPlatform platform = TargetPlatform.android}) =>
    ListenableBuilder(
      listenable: AppLocale.instance,
      builder: (context, _) => MaterialApp(
        locale: AppLocale.instance.locale,
        supportedLocales: AppLocale.supportedLocales,
        localizationsDelegates: AppLocale.delegates,
        localeListResolutionCallback: AppLocale.resolve,
        theme: ThemeData(platform: platform),
        home: Scaffold(body: child),
      ),
    );

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    activeLanguage = 'zh-Hans';
  });
  tearDown(() {
    binding.platformDispatcher.clearLocalesTestValue();
    activeLanguage = 'zh-Hans';
  });

  test(
    'host headings and media controls translate without changing provider data',
    () {
      final data = <String, dynamic>{
        'song': {'title': 'ID: wy (id: 1)'},
        'artist': {'title': '作者: 中文名字 (id: 2)', 'children': []},
        'album': {'title': '专辑: 中文专辑', 'visible': true},
      };
      final menu = TrackIdentityMenu(data, 'wy');
      activeLanguage = 'en';
      expect(menu.items[1].label, 'Artist: 中文名字 (id: 2)');
      expect(menu.items[2].label, 'Album: 中文专辑');
      expect(data['artist']['title'], '作者: 中文名字 (id: 2)');
      expect(
        mediaNotificationControls(playing: false, favorite: false)[2].label,
        'Play',
      );
      activeLanguage = 'zh-Hant';
      expect(
        mediaNotificationControls(playing: false, favorite: false)[3].label,
        '下一首',
      );
      for (final label in ['自动', '自動', 'Auto']) {
        expect(formatMvQualityLabel(label), 'AUTO');
      }
    },
  );

  test(
    'background download failure translates in every supported language',
    () {
      expect(translate('后台下载失败', 'zh-Hans'), '后台下载失败');
      expect(translate('后台下载失败', 'en'), 'Background download failed');
      expect(translate('后台下载失败', 'zh-Hant'), '背景下載失敗');
    },
  );

  test(
    'catalog coverage follows result arms without treating data as keys',
    () {
      final calls = _Calls();
      parseString(
        content: r"""
      void labels(String title, String status, bool selected) {
        tr('直接文案');
        tr((status == 'provider-value' ? '条件文案' : title));
        tr(switch (status) {
          'available' => selected ? '已选文案' : '未选文案',
          _ => '默认文案',
        });
        tr(title);
      }
    """,
      ).unit.accept(calls);
      expect(calls.keys, ['直接文案', '条件文案', '已选文案', '未选文案', '默认文案']);
    },
  );

  test('catalogs match, preserve placeholders and generated output', () {
    expect(english.keys.toSet(), traditionalChinese.keys.toSet());
    for (final entry in {
      'en': english,
      'zh_Hant': traditionalChinese,
    }.entries) {
      expect(
        jsonDecode(File('lib/l10n/${entry.key}.json').readAsStringSync()),
        entry.value,
      );
      for (final message in entry.value.entries) {
        Set<String> placeholders(String s) =>
            RegExp(r'\{[^{}]+\}').allMatches(s).map((m) => m[0]!).toSet();
        expect(message.value.trim(), isNotEmpty, reason: message.key);
        expect(
          placeholders(message.value),
          placeholders(message.key),
          reason: '${entry.key}: ${message.key}',
        );
      }
    }
    for (final file in Directory(
      'lib',
    ).listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart') || file.path.contains('l10n')) continue;
      final calls = _Calls();
      parseString(content: file.readAsStringSync()).unit.accept(calls);
      for (final key in calls.keys) {
        expect(english.containsKey(key), isTrue, reason: '${file.path}: $key');
      }
    }
    expect(
      translate('已保存 {0} 首已加载歌曲', 'en', ['{1}']),
      'Saved {1} loaded tracks',
    );
    expect(
      translate('模板至少需要一个变量，例如 {title}', 'en'),
      'Template needs at least one variable, such as {title}',
    );
    expect(translate('用户歌曲 🎵', 'en'), '用户歌曲 🎵');
  });

  test(
    'system matching handles scripts, regions and preferred-language lists',
    () {
      final cases = <Locale, String>{
        const Locale('zh'): 'zh-Hans',
        const Locale('zh', 'CN'): 'zh-Hans',
        const Locale('zh', 'SG'): 'zh-Hans',
        const Locale('zh', 'TW'): 'zh-Hant',
        const Locale('zh', 'HK'): 'zh-Hant',
        const Locale('zh', 'MO'): 'zh-Hant',
        const Locale.fromSubtags(
          languageCode: 'zh',
          scriptCode: 'Hans',
          countryCode: 'HK',
        ): 'zh-Hans',
        const Locale.fromSubtags(
          languageCode: 'zh',
          scriptCode: 'Hant',
          countryCode: 'CN',
        ): 'zh-Hant',
        const Locale('en', 'GB'): 'en',
        const Locale('fr'): 'en',
      };
      for (final entry in cases.entries) {
        expect(
          AppLocale.resolve([
            entry.key,
          ], AppLocale.supportedLocales).toLanguageTag(),
          entry.value,
        );
      }
      expect(
        AppLocale.resolve([
          const Locale('fr'),
          const Locale('zh', 'TW'),
        ], AppLocale.supportedLocales).toLanguageTag(),
        'zh-Hant',
      );
      expect(
        AppLocale.resolve(null, AppLocale.supportedLocales),
        const Locale('en'),
      );
    },
  );

  test(
    'preference defaults, persistence, corrupt values and ordered updates',
    () async {
      binding.platformDispatcher.localesTestValue = [const Locale('zh', 'HK')];
      final controller = AppLocale();
      addTearDown(controller.dispose);
      await controller.restore();
      expect(controller.language, AppLanguage.system);
      expect(activeLanguage, 'zh-Hant');
      await Future.wait([
        controller.update(AppLanguage.english),
        controller.update(AppLanguage.simplified),
      ]);
      expect(controller.language, AppLanguage.simplified);
      final restored = AppLocale();
      addTearDown(restored.dispose);
      await restored.restore();
      expect(restored.language, AppLanguage.simplified);
      await restored.update(AppLanguage.system);
      expect(activeLanguage, 'zh-Hant');
      for (final invalid in ['obsolete', 42]) {
        SharedPreferences.setMockInitialValues({
          AppLocale.preferenceKey: invalid,
        });
        await restored.restore();
        expect(restored.language, AppLanguage.system);
      }
    },
  );

  testWidgets(
    'live switching retains widget state and follows system changes',
    (tester) async {
      tester.platformDispatcher.localesTestValue = [const Locale('zh', 'CN')];
      await AppLocale.instance.restore();
      await tester.pumpWidget(_app(const _RetainedLabel()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('设置 0'));
      await tester.pump();
      final state = tester.state(find.byType(_RetainedLabel));
      await AppLocale.instance.update(AppLanguage.english);
      await tester.pumpAndSettle();
      expect(find.text('Settings 1'), findsOneWidget);
      expect(tester.state(find.byType(_RetainedLabel)), same(state));
      tester.platformDispatcher.localesTestValue = [const Locale('zh', 'TW')];
      await tester.pumpAndSettle();
      expect(find.text('Settings 1'), findsOneWidget);
      await AppLocale.instance.update(AppLanguage.system);
      await tester.pumpAndSettle();
      expect(find.text('設定 1'), findsOneWidget);
      tester.platformDispatcher.localesTestValue = [const Locale('zh', 'CN')];
      await tester.pumpAndSettle();
      expect(find.text('设置 1'), findsOneWidget);
    },
  );

  for (final language in AppLanguage.values.skip(1)) {
    for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
      testWidgets(
        '${language.name}: $platform selection toolbar and delegates',
        (tester) async {
          await AppLocale.instance.update(language);
          final controller = TextEditingController(text: 'BakaMusic selection');
          addTearDown(controller.dispose);
          await tester.pumpWidget(
            _app(TextField(controller: controller), platform: platform),
          );
          await tester.pumpAndSettle();
          final context = tester.element(find.byType(TextField));
          final copy = switch (language) {
            AppLanguage.simplified => '复制',
            AppLanguage.traditional => '複製',
            _ => 'Copy',
          };
          expect(MaterialLocalizations.of(context).copyButtonLabel, copy);
          expect(CupertinoLocalizations.of(context).copyButtonLabel, copy);
          await tester.tap(find.byType(TextField));
          controller.selection = const TextSelection(
            baseOffset: 0,
            extentOffset: 9,
          );
          await tester.pump();
          tester
              .state<EditableTextState>(find.byType(EditableText))
              .showToolbar();
          await tester.pumpAndSettle();
          expect(find.text(copy), findsWidgets);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('language selector is in appearance card and applies English', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await AppLocale.instance.update(AppLanguage.simplified);
    await tester.pumpWidget(
      _app(
        MiuixSystemTheme(
          child: MiuixScaffold(
            content: (padding) => SingleChildScrollView(
              padding: padding,
              child: AppearancePreferences(onError: () {}),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.ancestor(of: find.text('语言'), matching: find.byType(BakaCard)),
      findsOneWidget,
    );
    await tester.tap(find.text('语言'));
    await tester.pumpAndSettle();
    expect(find.text('简体中文'), findsWidgets);
    expect(find.text('繁體中文'), findsOneWidget);
    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(AppLocale.instance.language, AppLanguage.english);
    expect(find.text('Language'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
