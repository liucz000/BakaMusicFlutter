import '../../l10n/app_locale.dart';
import '../../services/player_service.dart';
import '../../services/workspace_service.dart';

String queueInsertionMessage(QueueInsertionResult result, String title) {
  if (result.intoDraft) {
    return tr(
      result.workspace == WorkspaceMode.local
          ? '已加入本地队列草稿：{0}'
          : '已加入在线队列草稿：{0}',
      [title],
    );
  }
  return tr('已插播：{0}', [title]);
}
