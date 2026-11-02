# Daily Recommendations

Plugins may export `getDailyRecommendations()` to replace the discovery hero with a playlist. Return a normal `sheetItem`; Flutter opens it through the existing collection detail flow. The plugin obtains tracks and playlist metadata through its standard playlist API.

The plugin owns account variables, service requests, display text, and refresh timing. Flutter handles readiness, stale responses, and retry timing. Plugins without this method keep the existing discovery hero.

QQ plugin uses `qq_user_id` from `https://mc.vsaa.cn/connect`. LyraMesh returns the cached daily playlist ID; the plugin then loads the playlist through the standard QQ playlist interface. The discovery view contains no provider-specific API or track data.
