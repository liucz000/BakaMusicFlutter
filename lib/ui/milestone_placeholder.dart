// BakaMusic - 里程碑占位页
//
// 骨架阶段所有 Tab 共用的占位视图。它刻意只陈述「这里将来放什么、被哪个里程碑
// 阻塞」，不提供任何可点击的假功能——docs/PLAN.md L47 明确禁止留「以后接上就行」
// 的空接口，两个废案都死在这上面。等 M0 的插件宿主真能拿到可播 URL 之后，这些
// 占位会被逐个替换成真实页面，而不是被逐个填充成假页面。

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

/// 占位页的一条说明：`title` 是将来的功能名，`summary` 是它依赖什么。
typedef PlaceholderEntry = (String title, String summary);

class MilestonePlaceholder extends StatelessWidget {
  const MilestonePlaceholder({
    super.key,
    required this.padding,
    required this.heading,
    required this.blockedBy,
    required this.entries,
  });

  /// 来自 [MiuixScaffold] content builder 的内边距。miuix 的 body 铺满整个
  /// scaffold，顶栏/底栏的高度由内容自己让位，所以这里必须把它交给 ListView。
  final EdgeInsets padding;

  final String heading;

  /// 阻塞这个页面的里程碑，直接写在页面上，避免 review 时靠猜。
  final String blockedBy;

  final List<PlaceholderEntry> entries;

  @override
  Widget build(BuildContext context) {
    final theme = MiuixTheme.of(context);

    return ListView(
      padding: padding.copyWith(bottom: padding.bottom + 32),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 4),
          child: MiuixText(
            heading,
            style: theme.textStyles.title4,
            color: theme.colors.onSurface,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
          child: MiuixText(
            blockedBy,
            style: theme.textStyles.body2,
            color: theme.colors.onSurfaceVariantSummary,
          ),
        ),
        for (final (index, entry) in entries.indexed) ...[
          if (index != 0) const MiuixHorizontalDivider(),
          MiuixBasicComponent(title: entry.$1, summary: entry.$2),
        ],
      ],
    );
  }
}
