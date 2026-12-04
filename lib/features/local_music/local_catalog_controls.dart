import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/strings.dart';
import '../../widgets/baka_menu.dart';

/// The same catalog preferences apply in both workspace entries.
class LocalCatalogPreferences {
  static String defaultLayout(String category) =>
      category == 'albums' || category == 'artists' ? 'grid' : 'list';

  static Future<String> readLayout(String category) async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final value = preferences.getString('local.catalog.$category.layout');
      return LocalCatalogLayoutMenu.options(category).containsKey(value)
          ? value!
          : defaultLayout(category);
    } catch (_) {
      return defaultLayout(category);
    }
  }

  static Future<void> writeLayout(String category, String value) async {
    final preferences = await SharedPreferences.getInstance();
    if (!await preferences.setString('local.catalog.$category.layout', value)) {
      await preferences.reload();
      throw StateError('Unable to save catalog layout');
    }
  }

  static Future<String> read(String category) async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final value = preferences.getString('local.catalog.$category.sort');
      return LocalCatalogSortMenu.options(category).containsKey(value)
          ? value!
          : 'title';
    } catch (_) {
      return 'title';
    }
  }

  static Future<void> write(String category, String value) async {
    final preferences = await SharedPreferences.getInstance();
    if (!await preferences.setString('local.catalog.$category.sort', value)) {
      await preferences.reload();
      throw StateError('Unable to save catalog sorting');
    }
  }
}

class LocalCatalogSortMenu extends StatelessWidget {
  const LocalCatalogSortMenu({
    super.key,
    required this.category,
    required this.value,
    required this.onChanged,
  });

  final String category, value;
  final ValueChanged<String> onChanged;

  static Map<String, String> options(String category) => {
    'title': category == 'songs' ? '歌名 · A–Z' : '名称 · A–Z',
    'titleDesc': category == 'songs' ? '歌名 · Z–A' : '名称 · Z–A',
    if (category == 'songs') ...{
      'artist': '艺术家',
      'album': '专辑',
      'fileName': '文件名',
      'duration': '时长 · 从短到长',
      'durationDesc': '时长 · 从长到短',
      'playCountDesc': '播放次数 · 从多到少',
      'modifiedDesc': '最近修改',
      'sizeDesc': '文件大小 · 从大到小',
    } else ...{
      if (category == 'albums') 'artist': '艺术家',
      'countDesc': '歌曲数 · 从多到少',
      'countAsc': '歌曲数 · 从少到多',
    },
  };

  @override
  Widget build(BuildContext context) => BakaMenu<String>(
    key: ValueKey('local-$category-sort'),
    tooltip: tr('排序'),
    selected: value,
    items: [
      for (final option in options(category).entries)
        BakaMenuItem(option.key, tr(option.value)),
    ],
    onSelected: onChanged,
    child: MediaQuery.sizeOf(context).width < 480
        ? const SizedBox.square(dimension: 48, child: Icon(Icons.sort_rounded))
        : Container(
            constraints: const BoxConstraints(maxWidth: 164),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.sort_rounded, size: 20),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    tr(options(category)[value] ?? '排序'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ),
                const SizedBox(width: 2),
                const Icon(Icons.expand_more_rounded, size: 16),
              ],
            ),
          ),
  );
}

class LocalCatalogLayoutMenu extends StatelessWidget {
  const LocalCatalogLayoutMenu({
    super.key,
    required this.category,
    required this.value,
    required this.onChanged,
  });
  final String category, value;
  final ValueChanged<String> onChanged;

  static Map<String, String> options(String category) => {
    'list': '封面列表',
    if (category == 'songs') 'compact': '紧凑列表' else 'grid': '封面网格',
  };

  @override
  Widget build(BuildContext context) => IconButton(
    key: ValueKey('local-$category-layout'),
    tooltip: tr('排布样式'),
    constraints: const BoxConstraints.tightFor(width: 48, height: 48),
    onPressed: () => onChanged(
      options(category).keys.firstWhere((option) => option != value),
    ),
    icon: Icon(
      value == 'grid'
          ? Icons.grid_view_rounded
          : value == 'compact'
          ? Icons.format_list_bulleted_rounded
          : Icons.view_agenda_outlined,
    ),
  );
}

/// One action order and count style for songs and every category.
class LocalCatalogToolbar extends StatelessWidget {
  const LocalCatalogToolbar({
    super.key,
    required this.count,
    required this.search,
    required this.layout,
    required this.sort,
  });
  final Widget count, search, layout, sort;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final summary = Expanded(child: count);
      if (constraints.maxWidth < 480 &&
          MediaQuery.sizeOf(context).width >= 480) {
        return Column(
          children: [
            Row(children: [summary, search, layout]),
            Align(alignment: AlignmentDirectional.centerEnd, child: sort),
          ],
        );
      }
      return Row(children: [summary, search, layout, sort]);
    },
  );
}
