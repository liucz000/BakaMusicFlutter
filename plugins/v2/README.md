# QuickJS V2 authoring kit

Start with [minimal-provider.js](minimal-provider.js). Its HTTP endpoint uses `.invalid` intentionally; replace it with an authorized API and map the response to explicit pages. [full-provider.js](full-provider.js) exercises every declared V2 capability with deterministic data. It performs no real recognition, authentication, remote discovery or playable-media delivery.

[types.d.ts](types.d.ts) supplies editor declarations. [SPEC.md](../../docs/design/plugin-v2/SPEC.md) defines the actual boundary, complete V1 mapping, SDK and known remaining work. [SOURCE_INVENTORY.md](SOURCE_INVENTORY.md) separates real provider migration candidates from these fixtures.

From the repository root:

```sh
node plugins/v2/check.cjs
node --check plugins/v2/minimal-provider.js
node --check plugins/v2/full-provider.js
node plugins/v2/check.cjs path/to/your-provider.js
```

With no arguments, the checker runs both examples against a deterministic fake SDK, exercises each capability and all returned cursor pages, checks authentication flag transitions, and rejects malformed page/capability examples. With file arguments, it checks only export/manifest/handler structure; it does not make unknown service calls. The checker uses only Node built-ins and needs no npm installation. It evaluates JavaScript, so use it only with trusted code. Node fixture success is separate from QuickJS/native-host tests and real device/service proof.

Publish a single source `.js` whose exact first line is `// @baka-provider 2`, with synchronous `module.exports = {manifest,handlers}`. The marker selects the lean native V2 runtime before evaluation. Keep a stable manifest id and semantic version. The file can update independently of the app through the existing installer. Do not publish engine-specific bytecode, leave runtime npm dependencies or distribute source credentials. `require` is intentionally absent inside the checker VM and V2 provider contract.

The full example's generic auth and recognition JSON is a fixture convention, not a standardized service schema. Its account flag is not a token. The dedicated `media.license` callback transports the existing native Apple request/result envelope; `auth.callback` must never be used as a media-key callback. The fixture returns an explicitly nonplayable marker, never a fake key or decryption module. Real Apple sources require authorized native-compatible results and separate playback validation.
