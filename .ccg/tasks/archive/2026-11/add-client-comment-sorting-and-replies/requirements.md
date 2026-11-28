# Client comment sorting and reply presentation

- Default to provider-owned hottest comments; expose hottest/newest choices with the exact `comments.list` wire values `hot` and `latest`.
- Switching order resets visible rows, deduplication and pagination, and retires asynchronous success, failure and finalization from the previous order.
- Preserve each actual upstream reply and its own author/avatar. Missing or failed avatars use a person placeholder. Do not imply an unavailable full reply fetch.
- Normalize newline encodings in native Rust, including legacy slash-n prose markers, while preserving URLs and recognizable paths.
- Keep Flutter responsible for comment presentation, accessible expansion and layout. Replace provider diagnostics in ordinary UI with useful retry wording; retain diagnostics in logs.
- Reference: `D:/Github/Music/lx-lxwalnut-music-mobile`, HEAD `595c913`, `src/screens/Comment/{index.tsx,utils.ts,components/CommentFloor.tsx,components/CommentText.tsx}`. Source inspection only, no device-validation claim.
- No plugin edits, search fix edits, external Claude, subagents, root task edits, deployment or device operations.

- Scope clarified with parent: optional opaque replyContext on comments.list selects an on-demand thread; item replyCount and quote remain separate from the actual returned replies. Contexts must be objects, <=16 KiB, and <=16 nested levels. Root/reply/quote normalization is limited to depth 8.
