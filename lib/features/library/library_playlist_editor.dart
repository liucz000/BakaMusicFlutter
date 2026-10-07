import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/strings.dart';
import '../../ui/adaptive/adaptive_dialog.dart';

/// One playlist name editor for every library owner.
class LibraryPlaylistEditor extends StatelessWidget {
  const LibraryPlaylistEditor({
    super.key,
    required this.show,
    required this.title,
    required this.controller,
    required this.onDismiss,
    required this.onSave,
    this.fieldKey,
    this.errorText,
    this.busy = false,
  });
  final bool show, busy;
  final String title;
  final TextEditingController controller;
  final VoidCallback onDismiss, onSave;
  final Key? fieldKey;
  final String? errorText;
  @override
  Widget build(BuildContext context) => AdaptiveOverlayDialog(
    show: show,
    title: title,
    onDismissRequest: onDismiss,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        MiuixTextField(
          key: fieldKey,
          controller: controller,
          label: tr('歌单名称'),
          singleLine: true,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) {
            if (!busy) onSave();
          },
        ),
        if (errorText != null) Text(errorText!),
        const SizedBox(height: 18),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 8,
          children: [
            MiuixTextButton(tr('取消'), onPressed: onDismiss),
            MiuixButton(
              onPressed: busy ? null : onSave,
              colors: MiuixButtonDefaults.buttonColorsPrimary(context),
              child: Text(tr('保存')),
            ),
          ],
        ),
      ],
    ),
  );
}
