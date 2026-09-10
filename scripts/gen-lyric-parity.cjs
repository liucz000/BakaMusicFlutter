const fs=require('fs');
require('../rust/crates/baka-plugin-host/src/shim/amll_parser.js');
const cases=[
 {name:'offset',rawLrc:'[offset:500]\n[1000,1000](1000,1000,0)word'},
 {name:'plain',rawLrc:'first\nsecond'},
 {name:'parallel',rawLrc:'[00:01.00]Hello\n[00:01.00]你好\n[00:03.00]World'},
 {name:'natural-role',artist:'甲 / 乙',rawLrc:'[00:01.00]甲：你好\n[00:03.00]甲：以后\n[00:05.00]乙：再见'},
 {name:'cross-line',artist:'甲 / 乙',rawLrc:'[00:01.00]（你好\n[00:03.00]再见）\n[00:05.00]以后'},
 {name:'lqe',rawLrc:'[Lyricify Quick Export]\n[lyrics: format@Lyricify Syllable]\n[2]Hello(1000,1000)\n[translation: format@LRC]\n[00:01.00]你好'},

 {name:'lrc',rawLrc:'[00:01.00]Hello\n[00:03.00]World'},
 {name:'qrc',rawLrc:'[1000,2000]Hello(1000,1000) world(2000,1000)'},
 {name:'yrc',rawLrc:'[1000,2000](1000,1000,0)Hello (2000,1000,0)world'},
 {name:'translation',rawLrc:'[00:01.00]Hello\n[00:03.00]World',translation:'[00:01.02]你好\n[00:03.00]世界'},
 {name:'roles',rawLrc:'[00:01.00]v1:Hello\n[00:03.00]v2:World'},
 {name:'lys',rawLrc:'[2]Hello(1000,1000) world(2000,1000)'},
 {name:'lyl',rawLrc:'[type:LyricifyLines]\n[1000,3000]Hello'},
 {name:'eslrc',rawLrc:'[00:01.00]Hello[00:02.00] world[00:03.00]'},
 {name:'parenthetical',artist:'甲 / 乙',rawLrc:'[00:01.00]你好（再见）\n[00:03.00]以后'},
];
for(const c of cases)c.expected=globalThis.__bakaParseLyric(c,{artist:c.artist});
fs.writeFileSync('rust/crates/baka-plugin-host/tests/lyric_parity.json',JSON.stringify(cases,null,2));
