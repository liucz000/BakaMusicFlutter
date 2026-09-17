// Generate deterministic, credential-free Node/PC adapter contract fixtures.
// node scripts/gen-lx-runtime-parity.cjs [../BakaMusic] [--check]
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const crypto = require('node:crypto');
const upstream = path.resolve(process.argv.slice(2).find(a => a !== '--check') || '../BakaMusic');
const source = fs.readFileSync(path.join(upstream, 'src/shared/plugin-manager/lx-adapter.ts'), 'utf8');
const ts = require(path.join(upstream, 'node_modules/typescript'));
const adapter = ts.transpileModule(source, {compilerOptions: {
  target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.ES2020,
}}).outputText.replace(/export /g, '');
const context = vm.createContext({URL, URLSearchParams, AbortController, AbortSignal});
vm.runInContext(adapter, context);
const cases = [];
function fixture(group, name, expression) {
  cases.push({group, name, expression, expected: vm.runInContext(expression, context)});
}
fixture('web', 'URL components and relative resolution', `(() => {
  const u = new URL('../歌曲?q=a b#片段', 'https://user:pass@例子.测试:443/a/b/');
  return ['href','origin','protocol','username','password','host','hostname','port','pathname','search','hash'].map(k => u[k]);
})()`);
fixture('web', 'URL setters and live search parameters', `(() => {
  const u = new URL('http://a.test:80/a?x=1&x=2&y=3'), p = u.searchParams;
  p.set('x','a b~'); p.append('z','中文'); u.hostname = '[::1]'; u.port = '8080';
  u.protocol = 'https:'; u.username = 'a b'; u.password = 'p@ss'; u.pathname = '/a b';
  const before = u.href; u.search = '?new=1&new=2'; const live = [...p];
  u.href = 'https://last.test/?last=ok';
  return {before,live,same:p===u.searchParams,last:[...p],json:JSON.stringify(u)};
})()`);
fixture('web', 'invalid component assignments and URL parsing', `(() => {
  const u = new URL('https://example.test/a'); u.port = 'invalid'; u.host = 'bad host';
  return {href:u.href, bad:URL.canParse('http://'), relative:URL.canParse('/b',u), parsed:URL.parse('bad'), opaque:new URL('mailto:a@example.test').origin};
})()`);
fixture('web', 'form encoding duplicates malformed percent and stable sorting', `(() => {
  const p = new URLSearchParams('b=1&a=old&a=second&b=2&broken=%FF%&plus=a+b');
  p.set('a'," !'()~*"); p.append('中文','中 文'); p.sort();
  const entries=[...p]; p.delete('b','1');
  return {entries,keys:[...p.keys()],values:[...p.values()],all:p.getAll('b'),size:p.size,has:p.has('b','2'),text:p.toString()};
})()`);
fixture('web', 'iterators copy entries and observe mutation', `(() => {
  const p = new URLSearchParams(new Map([['a','1'],['b','2']]));
  const first = p.entries().next().value; first[1]='changed';
  const seen=[]; p.forEach((value,key) => {seen.push([key,value]); if(key==='a') p.append('c','3');});
  return {text:p.toString(),seen,record:new URLSearchParams({a:[1,2],b:null}).toString()};
})()`);
fixture('web', 'AbortController dispatch reason and duplicate listeners', `(() => {
  const c = new AbortController(), seen=[];
  const listener=function(e){seen.push([this===c.signal,e.type,e.target===c.signal,c.signal.reason]);};
  c.signal.addEventListener('abort',listener,{once:true}); c.signal.addEventListener('abort',listener);
  const removed=()=>seen.push('removed'); c.signal.addEventListener('abort',removed); c.signal.removeEventListener('abort',removed);
  c.signal.onabort=()=>seen.push('onabort'); c.abort('reason'); c.abort('ignored');
  let thrown; try {c.signal.throwIfAborted();} catch(e) {thrown=e;}
  return {seen,thrown,aborted:c.signal.aborted,defaultName:AbortSignal.abort().reason.name};
})()`);
fixture('web', 'onabort retains listener registration order', `(() => {
  const c=new AbortController(),seen=[];
  c.signal.onabort=()=>seen.push('replaced');
  c.signal.addEventListener('abort',()=>seen.push('listener'));
  c.signal.onabort=()=>seen.push('first');
  c.abort(); return seen;
})()`);
const track = {id:'fixture',title:'Song',artist:'Singer',album:'Album',duration:185000, songmid:'mid',
  qualities:{'128k':{size:1000,hash:'base'},'320k':{size:2000,hash:'high'},flac:{size:3000,hash:'lossless'}},
  hash:'legacy', '320hash':'legacy-high', sqhash:'legacy-lossless', ResFileHash:'legacy-hires',
  audio_id:123, mediaMid:'media', albumMid:'album-mid', songId:456, copyrightId:'copyright', lrcUrl:'https://example.test/lyric'};
for (const platform of ['kw','kg','tx','wy','mg']) {
  fixture('adapter', `${platform} musicInfo`, `toLxMusicInfo(${JSON.stringify(platform)}, replaceLxMusicQualities(${JSON.stringify(track)}, ['128k','320k','flac','master'], true))`);
}
fixture('adapter','quality fallback order', `getLxQualityFallbacks('flac', ['128k','flac','master','320k'])`);
fixture('adapter','script header metadata', `parseLxScriptInfo(${JSON.stringify('/**\n * @name Fixture\n * @version 2\n * @author Author\n * @homepage https://example.test\n */')},'fallback')`);
const output = JSON.stringify({nodeVersion:process.version,adapterSha256:crypto.createHash('sha256').update(source.replace(/\r\n/g,'\n')).digest('hex'),cases},null,2)+'\n';
const target = path.join(__dirname,'../rust/crates/baka-plugin-host/tests/lx_desktop_parity.json');
if (process.argv.includes('--check')) {
  if (fs.readFileSync(target,'utf8') !== output) throw new Error('LX parity fixture drift; review and regenerate');
} else fs.writeFileSync(target,output);
console.log(`${cases.length} LX parity cases ${process.argv.includes('--check')?'verified':'generated'}`);
