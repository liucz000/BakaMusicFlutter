# Home refresh

Use the existing Flutter Miuix pull-to-refresh, matching the official reference at D:/Github/Android/miuix (e58b388ffe3ed8d29af2c4d38eedc5907a58066c), miuix-ui/src/commonMain/kotlin/top/yukonga/miuix/kmp/basic/PullToRefresh.kt and example/shared/src/commonMain/kotlin/PullToRefreshPage.kt.

Pass scaffold content padding to offset the indicator below the blurred app bar; keep list padding and existing shell scroll ownership. Bind refresh to actual loading state; remove the home linear refresh banner. Preserve tag reload, retry and discovery behavior. Validate actual pull gestures and header geometry plus existing home tests. Source inspection is not device evidence. External Claude calls are disabled by user instruction.
