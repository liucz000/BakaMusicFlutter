# Source display audit

The reported author/chart leak originates in `MusicEntity.subtitle`: missing
creator metadata previously fell back to the canonical provider package ID.
Artist, chart, sheet and album details share `CollectionPage`; search result rows
and artist album rows consume the same presentation object. The previous
`9b6ae6a` fix covered discovery headings/tiles but not this shared fallback.

| Audited surface | Result |
| --- | --- |
| Author/artist, chart, playlist, album details | Shared subtitle resolves current manifest; mounted labels observe catalog changes without fetching or clearing content. |
| Artist album rows and album search dates | Creator/date fields retained; missing creator resolves installed name. |
| Search results, source picker and hot-search origin | Shared name helper; canonical IDs remain search/request ownership. |
| Home source picker, discovery more headings and chart cards | Existing individual lookups consolidated under shared helper. |
| Plugin cards, metadata and resolver selection | Current/disabled manifest names; protocol compatibility resolves every matching installed provider name. |
| Retired plugin cards and upgrade dialogs | Record-specific saved name handles shared old/current IDs; missing names cannot expose synthesized IDs. |
| Pinned upgrade recovery target | Current installed name wins over stale saved names; missing targets use a genuine saved name or localized generic text. |
| Batch plugin update errors | Diagnostic prefix retains the canonical package ID per user clarification. |
| Song more identity headings | Shared name supplied to native formatter; clipboard/navigation still carry original provider and entity IDs. |
| System music/video metadata | Album-less entries use shared source name and observe rename/removal/restore; actual albums, lyrics, media identity and playback state retained. |
| Download audio/video filename templates | Every production formatter call passes display name for `{platform}`; fallback and preview never show a provider ID. |
| Host-generated source errors and logs | Canonical source IDs retained for diagnosis per user clarification. |
| Local music and collection controls | Source authorization/native keys remain internal; reserved local music captions stay localized. |
| Android/iOS host code | No independent plugin source captions found in host UI. Shared Flutter/native identity boundaries own the relevant presentation. |

Searches covered sourceId/providerId/pluginId/platform fields and direct text,
subtitle/menu/error/media/filename interpolation throughout `lib`, plus native
identity formatting and Android/iOS host paths. Remaining IDs are request owners,
compatibility predicates, database/preferences keys, widget/media identity keys,
clipboard JSON or explicit technical errors/logs/source URLs. Provider-owned creator,
album, description and opaque metadata are preserved rather than rewritten.

Name resolution reads installed metadata, including disabled/restored plugins,
then saved installation text. Missing metadata uses localized music-plugin text;
the local-library owner uses localized local-music text. Source protocols never
identify a unique provider: two installed packages can share one protocol.
