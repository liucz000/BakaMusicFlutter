const fs = require('fs');
const http = require('http');
const path = require('path');
// Development-only decoder: place the extracted PAG and npm dependencies in
// the explicit analysis directory; no APK code is executed.
const root = path.resolve(process.argv[2] || 'build/kw-pag-analysis');
const { chromium } = require(path.join(root, 'node_modules/playwright'));
const server = http.createServer((req,res)=>{
  const file=path.join(root,decodeURIComponent(req.url.split('?')[0]));
  if(!file.startsWith(root+path.sep)) { res.writeHead(403);res.end();return; }
  if(req.url==='/'){res.end('<body style="margin:0;background:#783e41"><canvas id="pag"></canvas><script type="module">import { PAGInit } from "/node_modules/libpag/lib/libpag.esm.js";window.libpag={PAGInit};</script></body>');return;}
  res.setHeader('Content-Type',file.endsWith('.wasm')?'application/wasm':file.endsWith('.js')?'text/javascript':'application/octet-stream');
  fs.createReadStream(file).on('error',()=>res.end()).pipe(res);
});
(async()=>{
 await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
 const browser=await chromium.launch({channel:'msedge',headless:true,args:['--enable-unsafe-swiftshader']});
 const page=await browser.newPage({viewport:{width:750,height:400}});
 page.on('pageerror',error=>console.log(String(error)));
 page.on('console',msg=>console.log(msg.type(),msg.text()));
 page.on('requestfailed',req=>console.log(req.url(),req.failure()));
 await page.goto('http://127.0.0.1:'+server.address().port);
 console.log(await page.evaluate(async()=>{
   const PAG=await libpag.PAGInit({locateFile:()=>location.origin+'/node_modules/libpag/lib/libpag.wasm'});
   const file=await PAG.PAGFile.load(await (await fetch('/zp_playpage_bottom_anim.pag')).arrayBuffer());
   const canvas=document.getElementById('pag');canvas.width=file.width();canvas.height=file.height();
   const view=await PAG.PAGView.init(file,canvas,{useScale:false});
   window.file=file;window.view=view;window.PAG=PAG;
   function inspect(layer){
     const data={name:layer.layerName(),type:layer.layerType(),duration:layer.duration(),start:layer.startTime(),fps:layer.frameRate(),bounds:layer.getBounds(),alpha:layer.alpha(),visible:layer.visible()};
     if(layer.solidColor)data.color=layer.solidColor();
     if(layer.numChildren){data.children=[];for(let i=0;i<layer.numChildren();i++)data.children.push(inspect(layer.getLayerAt(i)));}
     return data;
   }
   const report={width:file.width(),height:file.height(),duration:file.duration(),fps:file.frameRate(),images:file.numImages(),videos:file.numVideos(),tree:inspect(file)};
   window.report=report;
   return JSON.stringify(report);
 }));
 fs.writeFileSync(path.join(root,'layers.json'),JSON.stringify(await page.evaluate(()=>window.report),null,2));
 const video=await page.evaluate(async()=>{
   const reader=view.player.videoReaders[0];
   return Array.from(new Uint8Array(await (await fetch(reader.getVideo().src)).arrayBuffer()));
 });
 fs.writeFileSync(path.join(root,'point-mask.mp4'),Buffer.from(video));
 await page.evaluate(()=>{
   for(let i=0;i<file.numChildren();i++) {
     const layer=file.getLayerAt(i);
     if(layer.solidColor)layer.setSolidColor({red:235,green:210,blue:210});
   }
 });
 for(const phase of [0,.125,.25,.375,.5,.625,.75,.875]){
  await page.evaluate(async phase=>{view.setProgress(phase);await view.flush();},phase);
  await page.locator('canvas').screenshot({path:path.join(root,`original-${phase}.png`)});
 }
 await page.evaluate(()=>{document.body.style.background='transparent';});
 await page.screenshot({path:path.join(root,'transparent.png'),omitBackground:true});
 // Browser video seeking intentionally tolerates nearby frames in real-time.
 // These screenshots are visual previews, never the production frame source.
 // pack_player_wave_mask.py --decode-video decodes all 90 MP4 frames offline.
 await browser.close(); server.close();
})().catch(error=>{console.error(error);server.close();process.exit(1);});
