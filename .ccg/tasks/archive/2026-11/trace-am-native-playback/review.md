# Native AM playback trace

- Executed the user-supplied downloaded plugin with the existing Windows lean QuickJS host (v2_probe.exe), then the actual Windows baka_ffi.dll playback entry. Credentials and raw payloads were retained only in local temporary files outside Git.
- Plugin: cc.baka.am 1.0.1; SHA-256 f452489284d0462945ab9883ea761af233279fa3e0624d77fd4ce4153e7ca61b.
- Search returned 20 songs. Selected public catalog track 1721464906 for reproduction.
- media.resolve(flac) succeeded and returned apple-hls. Its playlist returned HTTP 200 and contained two key declarations.
- Calling media.license with the current native flat request failed: `media.license: Apple Music：分片密钥标识无效`.
- Calling the same actual plugin with the same request inside {payload: request} succeeded and returned a populated key/decrypt envelope.
- Calling unmodified native __playbackResolve reproduced `apple_plugin_callback_failed` after 1569 ms.
- An in-memory experimental adaptation of only the downloaded plugin handler argument allowed the same full native playback resolver to return a source successfully after 5896 ms. This does not modify the original download, project code, installed app or package and is not audible playback evidence.
- The successful-source experiment emitted a separate Tokio worker panic during engine cleanup: `Cannot drop a runtime in a context where blocking is not allowed`. Process exit was 0; do not equate source resolution with a clean complete playback lifecycle. This issue was not investigated or changed in this inspection task.
- Root cause confirmed with real host execution: native media.license caller omits the V2 payload envelope expected by the actual downloaded plugin. Generic native callback error mapping hides the plugin exception.
- Validation: real remote plugin search/resolve/playlist/key calls, flat-versus-wrapped native-host reproduction, full FFI reproduction and temporary adaptation experiment. No application code changed; local archive diff review/check passed. Claude calls omitted per user override.
