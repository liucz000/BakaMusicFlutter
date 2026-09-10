// Local, deterministic device fixture. Generate the MP4 files per docs/MV.md.
const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');
const root = path.resolve(__dirname, '../artifacts/mv-fixture');
const port = Number(process.env.BAKA_MV_PORT || 18764);
const base = `http://127.0.0.1:${port}`;
const tracks = [
  { id: 1, title: 'MV Smoke Test', artist: 'Baka Test', mv: 123, duration: 30 },
  { id: 2, title: 'Audio Only Test', artist: 'Baka Test', duration: 30 },
];
const plugin = `module.exports={platform:'MV Smoke Fixture',version:'1',supportedSearchType:['music'],supportedVideoQualities:['720p','360p'],supportedQualities:['128k'],
search:async()=>({isEnd:true,data:${JSON.stringify(tracks)}}),
getMediaSource:async()=>({url:'${base}/720p.mp4',headers:{Referer:'https://mv.fixture/'}}),
getMvSource:async(t,q)=>{const quality=q==='360p'?'360p':'720p';return {url:'${base}/'+quality+'.mp4',headers:{Referer:'https://mv.fixture/'},videoQuality:quality,availableVideoQualities:[{key:'720p',label:'720p HD'},{key:'360p',label:'360p SD'}],backupUrls:['${base}/'+quality+'.mp4?backup=1']};}};`;

http.createServer((req, res) => {
  const url = new URL(req.url, base);
  if (url.pathname === '/plugin.js') {
    res.writeHead(200, { 'Content-Type': 'text/javascript; charset=utf-8' });
    res.end(plugin);
    return;
  }
  const filename = ({ '/720p.mp4': '720p.mp4', '/360p.mp4': '360p.mp4' })[url.pathname];
  if (!filename || req.headers.referer !== 'https://mv.fixture/') {
    res.writeHead(403); res.end(); return;
  }
  const file = path.join(root, filename);
  if (!fs.existsSync(file)) { res.writeHead(404); res.end(); return; }
  const size = fs.statSync(file).size;
  const range = /^bytes=(\d+)-(\d*)$/.exec(req.headers.range || '');
  const start = range ? Number(range[1]) : 0;
  const end = range && range[2] ? Math.min(Number(range[2]), size - 1) : size - 1;
  if (start >= size || start > end) { res.writeHead(416); res.end(); return; }
  res.writeHead(range ? 206 : 200, {
    'Content-Type': 'video/mp4', 'Accept-Ranges': 'bytes',
    'Content-Length': end - start + 1,
    ...(range ? { 'Content-Range': `bytes ${start}-${end}/${size}` } : {}),
  });
  if (req.method === 'HEAD') { res.end(); return; }
  const stream = fs.createReadStream(file, { start, end });
  stream.pipe(res);
  res.on('close', () => stream.destroy());
}).listen(port, '127.0.0.1', () => console.log(`MV fixture: ${base}/plugin.js`));
