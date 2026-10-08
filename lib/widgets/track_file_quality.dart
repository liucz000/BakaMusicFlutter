import 'package:flutter/material.dart';

import '../l10n/app_locale.dart';

/// Original-file facts, independent of the current device's playback output.
class TrackFileQuality {
  const TrackFileQuality({
    required this.label,
    required this.properties,
    this.channels,
  });

  final String label;
  final int? channels;
  final List<(String, String)> properties;
}

/// File parameters in the local playback-quality sheet.
/// Read-only metadata uses normal contrast, rather than disabled-action opacity.
class TrackFileQualityCard extends StatelessWidget {
  const TrackFileQualityCard({
    super.key,
    this.quality,
    this.loading = false,
    this.showHeading = true,
  });

  final TrackFileQuality? quality;
  final bool loading;
  final bool showHeading;

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showHeading) ...[
            Text(
              tr('文件音质'),
              style: theme.textTheme.labelMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
          ],
          Text(
            loading ? tr('正在读取文件信息…') : quality?.label ?? tr('文件信息暂不可用'),
            style: theme.textTheme.titleLarge?.copyWith(
              color: colors.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (!loading &&
              quality != null &&
              quality!.properties.isNotEmpty) ...[
            const SizedBox(height: 18),
            Wrap(
              spacing: 24,
              runSpacing: 14,
              children: [
                for (final property in quality!.properties)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        property.$1,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        property.$2,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurface,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// File channel layout; never describes or promises the device's actual output.
class TrackChannelCard extends StatelessWidget {
  const TrackChannelCard({super.key, required this.channels});

  final int channels;

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: colors.primaryContainer,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        children: [
          Icon(
            Icons.graphic_eq_rounded,
            size: 36,
            color: colors.onPrimaryContainer,
          ),
          const SizedBox(height: 12),
          Text(
            tr(switch (channels) {
              1 => '单声道',
              2 => '立体声',
              _ => '多声道',
            }),
            style: theme.textTheme.headlineSmall?.copyWith(
              color: colors.onPrimaryContainer,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            tr('{0} 声道', [channels]),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onPrimaryContainer,
            ),
          ),
        ],
      ),
    );
  }
}
