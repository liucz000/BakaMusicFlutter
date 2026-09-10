const fs=require('fs'), path=require('path');
const base=path.resolve(process.env.BAKA_NODE_MODULES || '../BakaMusic/node_modules');
const ts=require(path.join(base,'typescript'));
const webpack=require(path.join(base,'webpack'));
const dir=path.resolve('rust/crates/baka-plugin-host/src/shim/amll');
const versions=JSON.parse(fs.readFileSync(path.join(dir,'versions.json'),'utf8'));
for (const [name,version] of Object.entries(versions)) {
  if (require(path.join(base,name,'package.json')).version !== version) throw new Error('Version mismatch: '+name);
}
fs.writeFileSync(path.join(dir,'lyric-parser.compiled.js'),ts.transpileModule(fs.readFileSync(path.join(dir,'lyric-parser.ts'),'utf8'),{compilerOptions:{target:ts.ScriptTarget.ES2020,module:ts.ModuleKind.ESNext}}).outputText);
webpack({mode:'production',target:'web',entry:path.join(dir,'entry.js'),resolve:{modules:[base]},output:{path:path.dirname(dir),filename:'amll_parser.js',iife:true},optimization:{minimize:false},performance:{hints:false}},(err,stats)=>{if(err||stats.hasErrors()){console.error(err||stats.toString());process.exitCode=1;}else console.log(stats.toString({all:false,assets:true}));});

let decrypt=fs.readFileSync(path.join(dir,'lyric-decrypt.ts'),'utf8')
  .replace('import * as pako from "pako";', 'const pako = require("pako");')
  .replace('export function autoDecryptLyric', 'function autoDecryptLyric');
const start=decrypt.indexOf('function convertQrcXmlToRichQrc(');
const end=decrypt.indexOf('// ============ Auto Decrypt', start);
decrypt=decrypt.slice(0,start)+String.raw`function convertQrcXmlToRichQrc(xml: string): string {
 const match = /LyricContent="([\s\S]*?)"/.exec(xml);
 return match ? require("he").decode(match[1]).replace(/\r\n?/g, "\n") : xml;
}
`+decrypt.slice(end)+'\nglobalThis.__bakaDecodeLyric = autoDecryptLyric;';
fs.writeFileSync(path.join(dir,'../lyric_decrypt.js'),
  '// Ported from BakaMusic lyric-decrypt.ts; see amll licenses.\n(function(){\n'+
  ts.transpileModule(decrypt,{compilerOptions:{target:ts.ScriptTarget.ES2020,module:ts.ModuleKind.None}}).outputText+'\n})();\n');
