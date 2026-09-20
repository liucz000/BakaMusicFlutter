// Dependency-free state/markup checks. Not a browser layout or accessibility test.
const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const path=require('node:path');
function fixture(stored='no',throws=false){
  const elements=new Map(); const callbacks={};
  const element=key=>{if(!elements.has(key))elements.set(key,{innerHTML:'',textContent:'',style:{},open:false,value:'',showModal(){this.open=true},close(){this.open=false}});return elements.get(key)};
  const context=vm.createContext({document:{querySelector:element,body:{classList:{toggle(){}}},addEventListener:(name,fn)=>callbacks[name]=fn},localStorage:{getItem(){if(throws)throw Error();return stored},setItem(k,v){if(throws)throw Error();stored=v}},setTimeout:()=>1,clearTimeout(){},Date});
  vm.runInContext(fs.readFileSync(path.join(__dirname,'prototype.js'),'utf8'),context);
  return {run:code=>vm.runInContext(code,context),el:element,stored:()=>stored,callbacks};
}
test('fresh start hides online workspace and local settings network entries',()=>{const f=fixture();assert.equal(f.el('#modes').innerHTML,'');f.run("action('page:设置')");assert.doesNotMatch(f.el('#main').innerHTML,/在线|插件|登录|工作区/)});
test('seven activations require confirmation',()=>{const f=fixture();f.run("action('about');for(let i=0;i<7;i++)action('version')");assert.equal(f.el('#sheet-title').textContent,'开启在线工作区？');assert.equal(f.run('unlocked'),false)});
test('cancel does not persist unlock',()=>{const f=fixture();f.run("action('about');for(let i=0;i<7;i++)action('version');action('close')");assert.equal(f.stored(),'no')});
test('activation delay resets counter',()=>{const f=fixture();f.run("action('about');action('version');lastTap=Date.now()-3000;action('version')");assert.equal(f.run('count'),1)});
test('confirmed unlock persists and exposes mode control',()=>{const f=fixture();f.run("action('unlock')");assert.equal(f.stored(),'yes');assert.match(f.el('#modes').innerHTML,/在线/)});
test('reload remains local after unlock',()=>{const f=fixture('yes');assert.equal(f.run('mode'),'local');assert.match(f.el('#modes').innerHTML,/在线/)});
test('mode changes retain local playback and page',()=>{const f=fixture('yes');f.run("action('play:2');action('page:曲库');action('mode:online');action('mode:local')");assert.equal(f.run('page'),'曲库');assert.equal(f.run('current.id'),2);assert.equal(f.run('playing'),true)});
test('relock hides switch without losing local playback',()=>{const f=fixture('yes');f.run("action('play:1');action('locked')");assert.equal(f.el('#modes').innerHTML,'');assert.equal(f.stored(),'no');assert.equal(f.run('current.id'),1)});
test('empty state and simulated import',()=>{const f=fixture();f.run('empty=true;render()');assert.match(f.el('#main').innerHTML,/让音乐住进来/);f.run("action('imported')");assert.equal(f.run('empty'),false);assert.equal(f.run('imported'),true)});
test('search returns matching songs and empty result',()=>{const f=fixture();f.run("query='雨停';");assert.match(f.run('results()'),/雨停之后/);assert.doesNotMatch(f.run('results()'),/沿着海岸/);f.run("query='zzzz'");assert.match(f.run('results()'),/没有找到/)});
test('search query is never interpolated as markup',()=>{const f=fixture();f.run(`query='<img onerror=alert(1)>'`);assert.doesNotMatch(f.run('results()'),/onerror/)});
test('favorites toggle independently of playing',()=>{const f=fixture();f.run("action('play:0');action('like:0');action('like:0')");assert.equal(f.run('favorite.size'),0);assert.equal(f.run('playing'),true)});
test('organize proposal is reversible',()=>{const f=fixture();f.run("action('accept')");assert.equal(f.run('tidy'),true);f.run("action('undo')");assert.equal(f.run('tidy'),false)});
test('all three layout options render',()=>{const f=fixture();for(const layout of ['shelf','list','desk']){f.run(`layout='${layout}';render()`);assert.match(f.el('#app').className,new RegExp(layout))}});
test('blocked storage keeps session functional',()=>{const f=fixture('no',true);f.run("action('unlock')");assert.equal(f.run('unlocked'),true);assert.equal(f.run('mode'),'online')});
test('HTML local assets exist',()=>{const html=fs.readFileSync(path.join(__dirname,'prototype.html'),'utf8');for(const [,ref]of html.matchAll(/(?:src|href)="([^"]+)"/g))assert.ok(fs.existsSync(path.resolve(__dirname,ref)),ref)});
