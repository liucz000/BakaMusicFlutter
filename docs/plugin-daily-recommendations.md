# Plugin daily recommendations

Online discovery checks the exported `getDailyRecommendations()` method on the currently selected plugin. A plugin that does not export it keeps the existing discovery layout. No provider name, fixed track count, timezone or service domain belongs in Flutter.

The plugin owns credentials, user-variable names, connection URLs, provider API calls, source-to-track mapping, recommendation titles and refresh boundaries. Return the following object:

```js
{
  state: 'ready', // unconfigured | login_required | blocked | updating | error
  title: 'Your daily picks',
  accountName: 'Music service',
  connectUrl: 'https://service.example/connect',
  date: '2026-11-02', // optional display text; plugin validates its source date
  refreshAt: 1793635200000, // future Unix milliseconds; plugin determines timezone
  sheetItem: { id: 'provider-owned-id', title: 'Your daily picks' },
  musicList: [/* normal MusicFree track objects */],
  isEnd: true
}
```

Non-ready states still return `title`, `accountName` and `connectUrl` where useful. Credentials must never appear in this response, URLs, sheet metadata or tracks. Connection URLs must use HTTPS without URL user information. Flutter treats provider titles/account names as content; standard surrounding messages use app localization.

The client places the section before curated playlists and charts, supports play-all through the shared player and opens `sheetItem` through the shared `CollectionPage`. The plugin must support this item through its existing `getMusicSheetInfo(sheet, page)`; any internal marker is plugin-owned. The QQ plugin uses a daily marker to reload the current account/day through its daily method when opening detail, instead of querying a previously captured TID directly.

The client retains results only in the live page. Plugin catalog/variable changes clear them and retire in-flight callbacks. Workspace permits, platform selection and request generations protect delivery. The plugin/service remains responsible for its own account-scoped caches. The section reloads at `refreshAt` and when the app resumes; updating/error states retry later. No stored daily songs survive a connection-variable change.

QQ plugin 1.3.0 obtains a user ID from LyraMesh `/connect` on the original domain or `https://qm.xww.ccwu.cc/connect`. The variable is `qq_user_id`, independent of playback API keys. QQ daily rules and Beijing midnight checks live in the plugin/service. Other platforms can return another title, count, connection destination and refresh timestamp without client changes.
