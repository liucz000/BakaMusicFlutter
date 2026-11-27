# QuickJS V2 authoring archive

This directory preserves the Flutter contract authoring kit and synthetic test fixtures beside the canonical design. It is not the application plugin distribution repository. Public provider sources belong to `D:/Github/Music/baka-plugins/plugins`; server-only internal sources belong to `D:/Github/Music/LyraMesh/assets/plugins`. Keep these families separate. The shared vectors and checker remain executable regression tools, and the application does not install these examples automatically.

The current authoring target is the [V2-only canonical contract](../CANONICAL_CONTRACT.md). Every manifest declares `kind`, stable `id`, full author attribution, and either provider `sourceId` or resolver `sources`. The source runtime uses explicit bindings. Authoring checks do not establish installed-app or live-service validation.

Start with [minimal-provider.js](minimal-provider.js). Its HTTP endpoint uses `.invalid` intentionally; replace it with an authorized API and map the response to explicit pages. [full-provider.js](full-provider.js) exercises every declared V2 capability with deterministic data. It performs no real recognition, authentication, remote discovery or playable-media delivery.

[types.d.ts](types.d.ts) supplies editor declarations. [SPEC.md](../SPEC.md) defines the actual boundary, canonical capabilities, SDK and verification limits. [SOURCE_INVENTORY.md](SOURCE_INVENTORY.md) separates real provider migration candidates from these fixtures.

For a known missing quality, throw an `Error` with `code: 'quality_unavailable'`.
See SPEC.md's error allowlist and `PluginFailureCode` in the declarations.
Free-form error messages never authorize download quality fallback. Source
decryption, lyric packets and key envelopes remain independently updatable plugin
logic; the native coordinator owns task identity, scheduling and recovery.

From the repository root:

```sh
node docs/design/plugin-v2/authoring/check.cjs
node --test docs/design/plugin-v2/authoring/contract.test.cjs
node --check docs/design/plugin-v2/authoring/minimal-provider.js
node --check docs/design/plugin-v2/authoring/full-provider.js
node --check docs/design/plugin-v2/authoring/minimal-resolver.js
node docs/design/plugin-v2/authoring/check.cjs path/to/your-provider.js
```

With no arguments, the checker runs both examples against a deterministic fake SDK, exercises each capability and all returned cursor pages, checks authentication flag transitions, and rejects malformed page/capability examples. With file arguments, it checks only export/manifest/handler structure; it does not make unknown service calls. The checker uses only Node built-ins and needs no npm installation. It evaluates JavaScript, so use it only with trusted code. Node fixture success is separate from QuickJS/native-host tests and real device/service proof.

[minimal-resolver.js](minimal-resolver.js) is a resolver fixture. The contract test pairs it explicitly with the minimal provider, calls provider-owned `media.prepare`, then resolves media without changing entity ownership. Resolver manifests may expose only media resolution, video and license callbacks. `contract-vectors.json` is shared with Rust and Dart tests so publication, native and client validation agree; all three preserve numeric versus string IDs and normalize safe integral JSON numbers.

Publish a single source `.js` whose exact first line is `// @baka-provider 2`, with synchronous `module.exports = {manifest,handlers}`. The marker selects the lean native V2 runtime before evaluation. Keep a stable manifest id and semantic version. The file can update independently of the app through the existing installer. Do not publish engine-specific bytecode, leave runtime npm dependencies or distribute source credentials. `require` is intentionally absent inside the checker VM and V2 provider contract.

The full example's generic auth and recognition JSON is a fixture convention, not a standardized service schema. Its account flag is not a token. The dedicated `media.license` callback transports the existing native Apple request/result envelope; `auth.callback` must never be used as a media-key callback. The fixture returns an explicitly nonplayable marker, never a fake key or decryption module. Real Apple sources require authorized native-compatible results and separate playback validation.
