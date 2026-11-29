# V2 offline foundation compatibility

User asks what client/plugin/snapshot limits remain and whether V1 foundation behavior can be supported in V2: scan existing local files first, search network only if needed, download large music into a bounded approximately10GB cache, replay listened music offline, and operate a local proxy. Determine actual source-level limits and avoid conflating16MiB JSON/HTTP buffering with file/media streaming.

Analyze V1 filesystem/server contracts and V2 SDK admission separately from native playback/download/proxy/cache capabilities. Preserve Android original-local-file policy, workspace/network permissions and provider ownership. Prefer native Rust for file/cache/proxy logic and existing shared player/downloader. Do not solve large-file support by buffering arbitrarily large files in JavaScript. Ask for the actual V1 foundation source while progressing independent runtime analysis. External Claude calls are prohibited. Root owns integration, any implementation plan, final review and task archival.

## Scope correction from latest user steering

The user explicitly says to focus on restrictions first and defer the custom-foundation request. This task now audits only. No runtime/API/cache/proxy implementation or limit changes are authorized in this turn. The earlier foundation use case is context for distinguishing buffered-plugin limits from native media capabilities. User confirmed no original foundation source is available.
