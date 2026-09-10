// Read the desktop implementation directly; JS is used only as a test oracle.
const fs = require('node:fs');
const path = require('node:path');
const { createRequire } = require('node:module');
const root = path.resolve(process.argv[2] || '../BakaMusic');
const desktopRequire = createRequire(path.join(root, 'package.json'));
desktopRequire('ts-node').register({ transpileOnly: true, project: path.join(root, 'tsconfig.json') });
const xml = desktopRequire('@xmldom/xmldom');
global.DOMParser = xml.DOMParser;
global.document = { implementation: new xml.DOMImplementation() };
global.XMLSerializer = xml.XMLSerializer;
const modulePath = path.join(root, 'src/renderer/utils/lyric-parser.ts');
const exported = desktopRequire(modulePath);
const Original = exported.default;
const cases = [];
let suite = 'sample';
exported.default = class extends Original {
  constructor(raw, options) {
    super(raw, options);
    cases.push({ name: `${suite}-${cases.length}`, rawLrc: raw, ...options,
      artist: options?.musicItem?.artist,
      expected: JSON.parse(JSON.stringify(this.getLyricItems())) });
  }
};
for (const name of ['lyric-formats', 'lyric-duet', 'phase4-data']) {
  suite = name;
  desktopRequire(path.join(root, `scripts/${name}.test.cjs`));
}
if (process.argv[3]) {
  suite = 'qq-579704844-import';
  new exported.default(fs.readFileSync(process.argv[3], 'utf8'), {
    musicItem: { artist: 'monet / 花隈千冬', title: '分かっちゃいないね (feat.花隈千冬)' }
  });
}
const livePath = path.resolve('artifacts/qq-579704844-lyric.json');
if (fs.existsSync(livePath)) {
  suite = 'qq-579704844-live';
  const live = JSON.parse(fs.readFileSync(livePath, 'utf8'));
  new exported.default(live.rawLrc, { translation: live.translation,
    romanization: live.romanization, musicItem: { artist: 'monet / 花隈千冬' } });
}
const output = path.resolve('rust/crates/baka-plugin-host/tests/desktop_lyric_parity.json');
fs.writeFileSync(output, JSON.stringify(cases, null, 2) + '\n');
console.log(`Captured ${cases.length} cases from ${modulePath}`);
