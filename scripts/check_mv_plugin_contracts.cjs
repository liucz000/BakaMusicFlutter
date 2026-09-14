// Exercise the actual seven plugin entrypoints with deterministic HTTP fixtures.
// No live API credentials, requests or plugin files are changed.
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const root = process.argv[2];
if (!root) throw Error('Usage: node scripts/check_mv_plugin_contracts.cjs PLUGIN_DIRECTORY [OUTPUT_JSON]');
const quiet = { log(){}, warn(){}, error(){} };
const cryptoValue = { toString: () => 'fixture', ciphertext: {toString: () => 'fixture'} };
const cryptoJs = { enc: { Utf8: {parse:v=>v}, Hex: {}, Base64: {parse:v=>v} }, mode: {CBC:{},ECB:{}}, pad: {Pkcs7:{}}, AES:{encrypt:()=>cryptoValue}, MD5:()=>cryptoValue, SHA256:()=>cryptoValue };
const big = () => ({modPow:()=>({toString:()=> '1'})});
const tracks = {
  wy:{id:42,mv:123}, qq:{id:'song',mv:'videoid'}, kg:{id:'song',mv:'a'.repeat(32)},
  kw:{id:42,mv:123}, mg:{id:42,mvId:123}, bilibili:{id:'BVfixture',bvid:'BVfixture',cid:42},
  qishui:{id:'video',is_video:true,videoId:'video',qualities:{'1080p':{url:'https://video.test/qishui.mp4',size:4096,width:1920,height:1080,videoQuality:'1080p'}}},
};
function response(plugin,url,config) {
  if(plugin==='wy') return {status:200,data:{code:200,data:{url:'https://video.test/wy.mp4',r:1080,size:4096}}};
  if(plugin==='qq') return {data:{getMVUrl:{data:{videoid:{mp4:[10,20,30,40,50].map(filetype=>({filetype,code:0,freeflow_url:[`https://video.test/qq-${filetype}.mp4`],fileSize:4096}))}}}}};
  if(plugin==='kg') return {data:{status:1,mvdata:Object.fromEntries(['sq','hd','sd','rq'].map(k=>[k,{downurl:`https://video.test/kg-${k}.mp4`,filesize:4096}]))}};
  if(plugin==='kw') return {data:'url=https://video.test/kw.mp4\r\nformat=mp4\r\nquality=MP4L\r\nbitrate=1000'};
  if(plugin==='mg') return url.includes('mvplayinfo') ? {data:{code:'000000',playUrl:'https://video.test/mg.m3u8'}} : {data:{resource:[{contentId:'fixture',rateFormats:[{formatType:'HQ',format:'HQ',url:'/fixture',size:4096}]}]}};
  if(plugin==='bilibili') {
    if(url.includes('/nav')) return {data:{code:0,data:{wbi_img:{img_url:'https://video.test/01234567890123456789012345678901.png',sub_url:'https://video.test/01234567890123456789012345678901.png'}}}};
    if(url.includes('playurl')) return {data:{code:0,data:{quality:80,timelength:120000,durl:[{url:'https://video.test/bilibili.mp4',size:4096}]}}};
    return {data:{code:0,data:{}}};
  }
  throw Error('Unexpected fixture request: '+plugin+' '+url);
}
(async()=>{
 const fixtures=[];
 for(const plugin of Object.keys(tracks)) {
  const axios=Object.assign(async config=>response(plugin,config.url,config),{
   get:async(url,config)=>response(plugin,url,config), post:async(url,data,config)=>response(plugin,url,config), defaults:{}, create(){return this;}
  }); axios.default=axios;
  const module={exports:{}};
  const context={module,exports:module.exports,console:quiet,Buffer,URL,URLSearchParams,setTimeout,clearTimeout,
   UPDATE_URL:'https://plugin.test/'+plugin+'.js',API_URL:'https://api.test/',API_KEY:'fixture',
   env:{getUserVariables:()=>({}),getItem:async()=>null,setItem:async()=>{}},
   require(name){if(name==='axios')return axios;if(name==='crypto-js')return cryptoJs;if(name==='big-integer')return big;if(name==='qs')return {stringify:o=>new URLSearchParams(o).toString()};if(name==='he')return {decode:v=>v};if(['crypto','buffer'].includes(name))return require('node:'+name);return {};}
  };
  vm.createContext(context);
  vm.runInContext(fs.readFileSync(path.join(root,plugin+'.js'),'utf8'),context,{filename:plugin+'.js',timeout:5000});
  assert.equal(typeof module.exports.getMvSource,'function',plugin);
  const source=await module.exports.getMvSource(tracks[plugin],'1080p');
  assert.ok(source?.url,plugin+' missing MV URL');
  assert.ok(source.videoQuality,plugin+' missing actual quality');
  assert.ok(source.availableVideoQualities?.length,plugin+' missing choices');
  // Store only synthetic transport fixtures; credentials and live URLs never enter the repo.
  assert.ok(source.url.startsWith('https://video.test/'));
  fixtures.push({plugin,declared:module.exports.supportedVideoQualities,source:{...source,headers:{Referer:'https://mv.test/','User-Agent':'MVFixture'},userAgent:'MVFixture'}});
  console.log(`${plugin}: ${source.videoQuality}, ${source.mimeType || 'sniff container'}, ${source.availableVideoQualities.length} choices`);
 }
 if(process.argv[3]) fs.writeFileSync(process.argv[3],JSON.stringify(fixtures,null,2)+'\n');
 console.log('7 plugin MV contracts passed (mock HTTP; not live availability proof).');
})().catch(error=>{console.error(error);process.exitCode=1;});
