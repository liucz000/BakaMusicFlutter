// Run against the actual desktop implementation, never a second hand-written oracle.
const fs = require('fs');
const path = require('path');
const root = process.argv[2] || 'D:/Github/Music/BakaMusic';
const ts = require(path.join(root, 'node_modules/typescript'));
const source = fs.readFileSync(path.join(root, 'src/common/music-identity.ts'), 'utf8');
const code = ts.transpileModule(source, {compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}}).outputText;
const mod = {exports:{}};
new Function('module','exports',code)(mod,mod.exports);
const m = mod.exports;
const inputs = [
 {}, {platform:'本地',id:'/music/a.flac',title:'本地歌曲',artist:'作者',album:'专辑'},
 {platform:'QQ',id:0,title:' song ',songmid:'abcdefgh',mid:'ignored',hash:'HASH',copyright_id:12,artist:'A',singerList:[{name:'A',id:1,mid:'000jNiaT2aHJb9'}],album:{id:2,mid:'albummid',name:'Album'}},
 {platform:'wy',id:12,songmid:12,hash:12,contentId:12,ar:[{name:'甲',id:1},{name:'乙',id:2}],album:'合集',albumId:3},
 {platform:'kw',artist:'A&B',artistId:'1&2',artistMid:'abcdefgh',album:''},
 {platform:'QQ',singerList:[{name:'A',id:'000jNiaT2aHJb9',avatar:'https://x/5639395138885805'}]},
 {platform:'qq',singerList:['A','B'],singerID:2,singerMID:'abcdefgh',album:{title:'标题'},albummid:'m'},
 {platform:'x',singerList:[null,false,{}],artists:[{name:'ignored',id:99}],artist:'Fallback',artist_id:7},
 {platform:'x',artist:'Daft Punk / Soft Cell / 迈克尔·杰克逊 / A · B / C feat. D',artistId:'1/2/3/4/5/6/7'},
 {platform:'x',singerList:[{name:'A&B',id:'1&2',mid:'first',avatar:'https://avatar'}]},
 {platform:'本地',singerList:[{name:'A',id:1},{name:'B',id:2}],album:{id:3,name:'Local'}},
 {platform:' ',artist:' ',album:' '},
];
for (const key of ['songid','songId','songMid','media_mid','mediaMid','FileHash','fileHash','copyrightId','copyright_id','contentId','content_id','albumid','albumId','album_id','AlbumID','albummid','albumMid','album_mid']) inputs.push({platform:'p',title:'T',artist:'A',album:'B',[key]:42});
for (const list of ['singerList','artists','ar','singer','singers','authors']) {
 for (const key of ['id','singerid','singerId','singer_id','singerID','artistId','artistid','artist_id','author_id','authorId','mid','pmid','singerMID','singerMid','singermid','singer_mid','artistMid','artistmid']) inputs.push({platform:'QQ',[list]:[{singerName:'Singer',[key]:'12345678x'}]});
}
const cases=inputs.map(input=>({input,expected:{
 song:{title:m.formatMusicSongIdTitle(input),copy:m.buildMusicSongCopyPayload(input)},
 artist:{title:'作者: '+m.formatMusicArtistTitle(input,'未知作者'),copy:m.buildMusicArtistCopyPayload(input),children:input.platform==='本地'?[]:m.getNavigableArtists(input).map(({entry,artistItem})=>({
 title:(entry.name||'未知作者')+((entry.artistId||entry.artistMid)?' ('+[entry.artistId?'id: '+entry.artistId:null,entry.artistMid&&entry.artistMid!==entry.artistId?'mid: '+entry.artistMid:null].filter(Boolean).join(', ')+')':''),
 copy:JSON.stringify({platform:input.platform,name:entry.name||'',...(entry.artistId?{artistId:entry.artistId}:{}),...(entry.artistMid&&entry.artistMid!==entry.artistId?{artistMid:entry.artistMid}:{})}),entity:artistItem}))},
 album:{title:'专辑: '+m.formatMusicAlbumTitle(input,'未知专辑'),copy:m.buildMusicAlbumCopyPayload(input),visible:!!input.album,entity:input.platform==='本地'?null:m.buildAlbumItemFromMusic(input)}
}}));
fs.mkdirSync('rust/crates/baka-ffi/tests',{recursive:true});
fs.writeFileSync('rust/crates/baka-ffi/tests/music_identity_parity.json',JSON.stringify(cases,null,2));
console.log(`Generated ${cases.length} desktop parity cases`);
(async () => {
 const inputs = [];
 for (const platform of ['QQ','qq音乐','酷我','kuwo','酷狗','kugou','咪咕','migu','网易','netease','wy','汽水','qishui','douyin','bilibili','B站','哔哩','unknown']) {
   for (const extra of [{id:42},{songmid:'mid',id:1},{bvid:'BV123'},{FileHash:'HASH',AlbumID:9},{copyright_id:12},{musicrid:'mUsIc_9'},{},{trackId:33}]) {
     inputs.push({platform,title:' Song ',artist:' A ',...extra});
   }
 }
 inputs.push({}, {id:'  x  '}, {title:' T '}, {artist:' A '});
 const out = [];
 for(const input of inputs) {
   for(const resolved of [null,'  https://share.example/song  ','  ']) {
     out.push({input,resolved,expected:await m.formatMusicSharePayload(input,async()=>resolved)});
   }
 }
 fs.writeFileSync('rust/crates/baka-ffi/tests/music_share_parity.json',JSON.stringify(out,null,2));
 console.log(`Generated ${out.length} desktop share cases`);
})();
