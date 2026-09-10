// Usage: node scripts/port-lx-adapter.cjs [path-to-BakaMusic]
const fs = require('fs');
const path = require('path');
const upstream = path.resolve(process.argv[2] || '../BakaMusic');
const ts = require(path.join(upstream, 'node_modules/typescript'));
const input = fs.readFileSync(path.join(upstream, 'src/shared/plugin-manager/lx-adapter.ts'), 'utf8');
const out = ts.transpileModule(input, {compilerOptions: {
  target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.ES2020,
}}).outputText.replace(/export /g, '');
fs.writeFileSync(path.join(__dirname, '../rust/crates/baka-plugin-host/src/lx_adapter.js'),
  '// Ported from BakaMusic src/shared/plugin-manager/lx-adapter.ts (GPL-3.0).\n' + out);
