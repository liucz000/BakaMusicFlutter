# Current user direction (supersedes previous compatibility plan)

- Main plugin repository is D:/Github/Music/baka-plugins.
- Remove the old plugin runtime and all compatibility execution paths, adapters, npm shims and LX event runtime. Do not preserve a V1-compatible alternate distribution.
- Redesign LX as explicit resolvers bound to canonical providers. Resolver activation changes only media resolution, never catalog identity, information, collection import ownership or displayed provider metadata.
- Replace URL/name/generated long installation identifiers with explicit stable V2 IDs. Audit all storage/routing/playback/import/download/cache/workspace/backup paths, preserving source-specific raw IDs and request context without routing by display names.
- Provider-specific lyrics/ekey/protocol rules remain independently replaceable provider code. Preserve author and all functional metadata.
- Existing user data should receive a deliberate one-time schema conversion rather than retaining an old plugin execution path. Never silently merge ambiguous identities, wipe history or truncate identities.
- Download P0 analysis/fix is explicitly deferred by user; do not implement a separate download patch now. Do not claim canonical provider IDs alone fix task admission: raw entity IDs may still be unbounded. Re-evaluate download admission against the new identity contract after the plugin cutover; preserve existing guards and defer scheduler/generation changes.
- Do not push unless requested; Claude calls remain prohibited. Continue all necessary local design, implementation, tests and Android arm64 build validation. Do not falsely claim device/service evidence.
