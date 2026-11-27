// Read-only own-baseline export/capability inventory. No network or settings.
const fs = require('node:fs');
const vm = require('node:vm');
const {execFileSync} = require('node:child_process');
const path = require('node:path');
const stub = new Proxy(function () {}, {
  get(_target, name) {
    if (name === Symbol.toPrimitive) return () => '0';
    if (name === 'toString') return () => '0';
    return stub;
  },
  apply() { return stub; },
  construct() { return stub; },
});
function exportsOf(source) {
  const context = {module:{exports:{}},exports:{},Buffer,UPDATE_URL:'',
    URL,URLSearchParams,require:()=>stub,console:{log(){},warn(){},error(){}}};
  vm.runInNewContext(source, context, {timeout:3000});
  return context.module.exports;
}
const rows=[];
for (const [family,repo,baseline,oldDir,newDir,names] of [
  ['internal','D:/Github/Music/LyraMesh','2d240c9','assets/plugins','assets/plugins',['qq','kg','wy','kw','joox','soda','soda-k']],
  ['public','D:/Github/Music/baka-plugins','20bfcc9','plugins','plugins/v2',['qq','kg','wy','kw','am','mg','bilibili']],
]) {
  for (const name of names) {
    const old=execFileSync('git',['-C',repo,'show',`${baseline}:${oldDir}/${name}.js`],{encoding:'utf8'});
    const current=fs.readFileSync(path.join(repo,newDir,name+'.js'),'utf8');
    try {
      const previous=exportsOf(old), next=exportsOf(current);
      const oldMethods=Object.keys(previous).filter(key=>typeof previous[key]==='function');
      const handlers=[];
      for(const [key,value] of Object.entries(next.handlers)) {
        if(typeof value==='function')handlers.push(key);
        else for(const child of Object.keys(value))handlers.push(key+'.'+child);
      }
      const functions=source=>new Set([...source.matchAll(/\bfunction\s+([\w$]+)\s*\(/g)].map(x=>x[1]));
      const a=functions(old),b=functions(current);
      rows.push({family,name,oldMethods,handlers,removedFunctions:[...a].filter(x=>!b.has(x))});
    } catch(error) { rows.push({family,name,error:error.message}); }
  }
}
process.stdout.write(JSON.stringify(rows,null,2)+'\n');
