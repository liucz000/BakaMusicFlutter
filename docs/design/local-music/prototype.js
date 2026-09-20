'use strict';
const $ = s => document.querySelector(s);
const songs = [
  {id:0,title:'沿着海岸慢慢走',artist:'蓝色房间',album:'海岸来信',time:'4:28',cover:'COAST / 01',tag:'FLAC · 24 bit / 48 kHz'},
  {id:1,title:'窗边的星期日',artist:'木间',album:'慢一点也好',time:'3:52',cover:'SLOW / 02',tag:'FLAC · 16 bit / 44.1 kHz'},
  {id:2,title:'雨停之后',artist:'小岛通信',album:'绿意回声',time:'5:06',cover:'ECHO / 03',tag:'MP3 · 320 kbps'},
  {id:3,title:'把夜色留住',artist:'夜航记录',album:'晚风经过',time:'4:14',cover:'NIGHT / 04',tag:'FLAC · 24 bit / 48 kHz'}
];
let unlocked = false;
try { unlocked = localStorage.getItem('baka-design-unlocked') === 'yes'; } catch {}
let mode='local', page='听听', current=null, playing=false, empty=false, favorite=new Set(), query='', category='歌曲', imported=false, tidy=false, count=0, lastTap=0, toastTimer, layout='shelf';
const pages={local:['听听','曲库','歌单','设置'],online:['首页','搜索','音乐库','设置']};
const savedPages={local:'听听',online:'首页'};
const cover=s=>`<div class="cover c${s.id}"><small>封面占位 / DEMO</small><strong>${s.cover.replace(' / ','<br>')}</strong><small>${s.album}</small></div>`;
const btn=(text,action,cls='')=>`<button class="${cls}" data-action="${action}">${text}</button>`;
function notify(text){$('#toast').textContent=text;$('#toast').style.display='block';clearTimeout(toastTimer);toastTimer=setTimeout(()=>$('#toast').style.display='none',3000);}
function persist(value){try{localStorage.setItem('baka-design-unlocked',value?'yes':'no');}catch{notify('浏览器未保存偏好；本次页面仍可切换');}}
function modal(title,body){$('#sheet-title').textContent=title;$('#sheet-body').innerHTML=body;if(!$('#sheet').open)$('#sheet').showModal();}
function tracks(items=songs){return items.map(s=>`<div class="track"><button class="play-track" data-action="play:${s.id}" aria-label="播放 ${s.title}"><span class="tile">${String(s.id+1).padStart(2,'0')}</span><span><b>${s.title}</b><small>${s.artist} · ${s.album}</small></span></button><span class="duration">${s.time}</span><button data-action="like:${s.id}" aria-label="${favorite.has(s.id)?'取消喜欢':'喜欢'} ${s.title}" aria-pressed="${favorite.has(s.id)}">${favorite.has(s.id)?'♥':'♡'}</button></div>`).join('');}
function albums(){return `<div class="albums">${songs.map(s=>`<button class="album" data-action="album:${s.id}">${cover(s)}<div><b>${s.album}</b><p>${s.artist} · 演示专辑</p></div></button>`).join('')}</div>`;}
function settingsRow(title,desc,action,label){return `<div class="settings-row"><div><b>${title}</b><p>${desc}</p></div>${btn(label,action)}</div>`;}
function render(){
  $('#app').className=`app ${layout}`;
  $('#modes').innerHTML=unlocked?['local','online'].map(m=>`<button data-action="mode:${m}" class="${m===mode?'selected':''}" aria-pressed="${m===mode}">${m==='local'?'本地':'在线'}</button>`).join(''):'';
  $('#nav').innerHTML=pages[mode].map(p=>`<button data-action="page:${p}" class="${p===page?'selected':''}" ${p===page?'aria-current="page"':''}>${p}</button>`).join('');
  const heading=`<div class="heading"><div><h1>${page}</h1><p>${mode==='online'?'另一面，按你的节奏打开。':'留一点时间给喜欢的声音。'}</p></div><div class="actions">${mode==='local'&&page!=='设置'?btn('＋ 添加','import','soft'):''}</div></div>`;
  let content='';
  if(page==='设置') content=`<h3>曲库与文件</h3><section class="panel">${settingsRow('音乐来源','管理文件夹、扫描与权限','sources','管理')}${settingsRow('整理中心','只处理你在意的事，原文件保持原样','tidy','查看')}</section><h3>播放与外观</h3><section class="panel">${settingsRow('外观','跟随项目语义色；原型提供明暗预览','theme','切换明暗')}${settingsRow('播放与歌词','封面 / 歌词水平分页；本地歌词优先','lyrics','查看说明')}</section>${unlocked?`<h3>工作区</h3><section class="panel">${settingsRow('表里切换','默认启动本地；在线数据独立保留',`mode:${mode==='local'?'online':'local'}`,'切换工作区')}${settingsRow('恢复纯本地','停止联网任务，隐藏模式入口','relock','恢复')}</section>`:''}<h3>关于</h3><section class="panel">${settingsRow('关于 BakaMusic','本地音乐，认真对待每一次聆听','about','打开')}</section>`;
  else if(mode==='online') content=`<section class="panel empty"><div class="eyebrow">在线工作区 · 交互示意</div><h2>${page==='搜索'?'搜索只发生在你选择的来源':'为另一面选择一个来源'}</h2><p>开启功能不等于添加来源。当前没有配置在线来源。</p><p>实际产品在这里接入既有首页、搜索、音乐库；原型不发起请求。</p>${btn('返回本地继续听','mode:local','primary')}</section>`;
  else if(empty) content=`<section class="panel empty"><div class="eyebrow">你的第一张私人唱片架</div><h2>让音乐住进来</h2><p>选几首喜欢的，或者带来整个文件夹。<br>先开始听，整理可以慢慢来。</p><div class="actions">${btn('选择文件','import','primary')}${btn('添加文件夹','import')}</div><p class="note">只在你选择时访问文件。不自动删除、不改动原件。</p></section>`;
  else if(page==='听听') content=`<div class="workspace"><div><section class="hero"><div><span class="eyebrow">${current?'继续听 · 已保留本次会话':'从一张专辑开始'}</span><h2>${current?current.album:'海岸来信'}</h2><p>${current?'切换页面，音乐仍然在场。':'不用赶路，听完这一首。'}</p><div class="actions">${btn(current?'继续聆听':'播放这张',`play:${current?current.id:0}`,'primary')}${btn('听一会','session')}</div></div>${cover(current||songs[0])}</section><div class="section-head"><h2>今天重逢</h2>${btn('为什么这些歌','why')}</div><div class="panel">${tracks(songs.slice(1,3))}</div></div><aside class="side-work"><div class="panel"><span class="eyebrow">音乐来源</span><h3>随身唱片架</h3><p>演示文件夹 · ${imported?'已完成一次模拟扫描':'等待你的下一次收藏'}</p>${btn('管理来源','sources','soft')}</div><div class="panel"><h3>整理收件箱</h3><p>${tidy?'本次提案已处理':'1 项标题补全建议'}</p>${btn('看看建议','tidy')}</div><div class="panel"><h3>当前会话</h3><p>${current?current.title:'还没有开始播放'}</p>${btn('查看队列','queue')}</div></aside></div><div class="section-head"><h2>我的唱片架</h2>${btn('查看曲库','page:曲库')}</div>${albums()}`;
  else if(page==='曲库') content=`<input type="search" id="search" placeholder="搜歌曲、专辑、艺术家" aria-label="搜索本地曲库"><div class="chips">${['歌曲','专辑','艺术家','文件夹'].map(c=>btn(c,`category:${c}`,category===c?'selected':'')).join('')}${btn('整理中心','tidy')}</div><div class="section-head"><h2>${category}</h2><span class="note">4 首演示曲目 · 本地索引</span></div><div id="results">${results()}</div>`;
  else content=`<section class="panel">${settingsRow('我喜欢',`${favorite.size} 首 · 跨会话收藏为生产设计，本原型仅当页保存`,'favorites','打开')}${settingsRow('一段刚好的时间','完整听完，不在最后一首中途切断','session','听一会')}${settingsRow('久别重逢','我喜欢 + 30 天未听；规则透明可编辑','smart','智能歌单')}</section><p class="note">手动歌单与智能歌单并存。自动结果可冻结为普通歌单。</p>`;
  $('#main').innerHTML=heading+content;if($('#search'))$('#search').value=query;renderPlayer();
}
function results(){const found=songs.filter(s=>`${s.title}${s.artist}${s.album}`.includes(query));if(query)return found.length?`<div class="panel">${tracks(found)}</div>`:'<section class="panel"><h3>没有找到匹配项</h3><p>试试艺术家或专辑名；搜索仅覆盖演示数据。</p></section>';if(category==='专辑')return albums();if(category==='艺术家')return `<div class="panel">${songs.map(s=>settingsRow(s.artist,'1 张演示专辑',`album:${s.id}`,'查看')).join('')}</div>`;if(category==='文件夹')return `<div class="panel">${settingsRow('Music / 我的唱片架','4 首 · 来源在线可读','folder','打开文件夹')}</div>`;return `<div class="panel">${tracks()}</div>`;}
function renderPlayer(){$('#player').innerHTML=current?`<div class="mini"><button data-action="now"><b>${current.title}</b><p>${current.artist} · 本地文件 · 模拟播放</p></button>${btn(playing?'暂停':'播放','pause','soft')}${btn('队列','queue')}</div>`:`<div class="mini"><div><b>你的音乐，随时在这里</b><p>选择一首开始 · 无真实音频</p></div>${btn('浏览曲库','page:曲库')}</div>`;}
function now(){modal('正在聆听',`${cover(current)}<h2>${current.title}</h2><p>${current.artist} · ${current.tag}</p><div class="progress"><span></span></div><p>01:32 / ${current.time} · 示意进度，无真实音频</p><div class="actions">${btn(playing?'暂停':'播放','pause','primary')}${btn('歌词页','lyrics')}${btn('队列','queue')}</div>`);}
function action(a){const [kind,value]=a.split(':');
  if(kind==='page'){page=value;savedPages[mode]=page;render();}
  else if(kind==='mode'){savedPages[mode]=page;mode=value;page=savedPages[mode];render();notify('工作区已切换；本地播放会话保持');}
  else if(kind==='play'){current=songs[Number(value)];playing=true;renderPlayer();notify(`模拟播放：${current.title}`);}
  else if(kind==='pause'){playing=!playing;renderPlayer();if($('#sheet').open&&$('#sheet-title').textContent==='正在聆听')now();}
  else if(kind==='like'){const id=Number(value);favorite.has(id)?favorite.delete(id):favorite.add(id);render();}
  else if(kind==='album'){const s=songs[Number(value)];modal(s.album,`${cover(s)}<p>${s.artist} · 专辑内容为演示占位</p>${tracks([s])}`);}
  else if(kind==='category'){category=value;render();}
  else if(kind==='now'&&current)now();
  else if(kind==='queue')modal('本次播放队列',`<p>实际只有一个播放会话；切换工作区不替换队列。</p>${tracks(current?[current]:[])}${current?'':'<p>选择一首歌开始。</p>'}`);
  else if(kind==='import')modal('把音乐带进来',`<p>演示来源：Music / 我的唱片架</p><section class="panel"><b>引用文件 · 不复制原件</b><p>此原型不访问文件。生产端按平台展示复制/引用及空间检查。</p><p>首批登记即可听，封面与标签稍后补全。</p></section><div class="actions">${btn('模拟导入 4 首','imported','primary')}${btn('暂时不添加','close')}</div>`);
  else if(kind==='imported'){empty=false;imported=true;$('#sheet').close();render();notify('模拟扫描完成：4 首可听，1 项整理建议');}
  else if(kind==='tidy')modal('整理收件箱',`<p>整理是邀请，不是待办压力。</p><section class="panel"><small>标题补全 · 来自文件名</small><h3>${tidy?'曲库显示：雨停之后':'03_雨停之后 → 雨停之后'}</h3><p>仅修改曲库显示层，原文件保持原样。</p></section><div class="actions">${btn(tidy?'撤销这次整理':'接受显示建议',tidy?'undo':'accept','primary')}${btn('以后再说','close')}</div>`);
  else if(kind==='accept'||kind==='undo'){tidy=kind==='accept';action('tidy');notify(tidy?'演示覆盖层已更新；可随时撤销':'已撤销演示修改');}
  else if(kind==='sources')modal('音乐来源',`<section class="panel"><b>Music / 我的唱片架</b><p>演示目录 · 4 首 · 可读</p><div class="actions">${btn('增量扫描','import')}${btn('重新定位','relink')}</div></section><p>权限失效与文件损坏分别展示。扫描中断不删除已入库记录。</p>`);
  else if(kind==='relink')modal('搬家续接',`<p>先选择新目录，再核对文件指纹。确认前保留原身份及收藏。</p><section class="panel"><b>Music → Archive / Music</b><p>交互示意；原型没有读取或比较文件。</p></section>${btn('返回来源','sources')}`);
  else if(kind==='folder')modal('我的唱片架',`<p>自然排序 · 文件夹上下文</p>${tracks()}`);
  else if(kind==='why')modal('为什么今天重逢',`<h3>来自你的收藏，不是热度榜。</h3><p>生产规则：喜欢、久未播放、实际收听时长与艺术家多样性。这里是固定演示曲目，没有读取你的历史。</p><p>记录不足时明确使用随机发现，不假装了解心情。</p>${btn('用这些条件建歌单','smart','soft')}`);
  else if(kind==='smart')modal('把发现保存为规则',`<section class="panel"><b>我喜欢 ＋ 30 天未听</b><p>每天在本机更新；关闭历史记录后提示规则覆盖不足。</p></section><p>生产界面支持 AND / OR 条件组、排除离线资源、预览数量与冻结结果。本原型仅展示规则。</p>${btn('查看已喜欢的演示歌曲','favorites')}`);
  else if(kind==='favorites')modal('我喜欢',favorite.size?tracks(songs.filter(s=>favorite.has(s.id))):'<p>点击歌曲旁的心形，把喜欢留在这里。</p>');
  else if(kind==='session')modal('听一会，不赶时间',`<h3>留出 20 分钟</h3><p>这组演示曲目共 17 分 40 秒。优先完整听完，不硬凑时长或截断音乐。</p>${tracks()}<div class="actions">${btn('从第一首开始','play:0','primary')}${btn('返回','close')}</div><p class="note">原型只模拟第一首播放；时长求解与队列提交由生产 Rust 核心负责。</p>`);
  else if(kind==='lyrics')modal('封面与歌词，各有位置',`<h3>左右轻扫，回到上次看到的地方。</h3><p>沿用 Baka 封面 / 歌词分页；歌词绘制由 Flutter 完成，解析、修复及时间计算由 Rust 完成。</p><p>本地侧优先用户覆盖、同名侧车和内嵌歌词。没有歌词时提供选择本地文件，不露出在线补词。</p><p class="note">本原型展示交互规范，不模拟歌词动画。</p>`);
  else if(kind==='about'){count=0;modal('关于 BakaMusic',`<h2>把喜欢的声音，留在身边。</h2><p>每一份收藏，都值得认真对待。</p><section class="panel">${settingsRow('版本','交互设计预览 · 非发布版本','version','0.1 · Design')}</section><p id="version-status" role="status"></p>`);}
  else if(kind==='version'){const now=Date.now();count=now-lastTap<=2000?count+1:1;lastTap=now;if(count>=7){count=0;modal('开启在线工作区？',`<p>开启后可随时切换本地与在线，默认仍从本地开始。</p><p>不会自动添加来源、上传曲库或开始请求。实际使用在线来源时需要联网。</p><div class="actions">${btn('开启并进入在线','unlock','primary')}${btn('保持现在这样','close')}</div>`);}else if(count>=4)$('#version-status').textContent=`再激活 ${7-count} 次`;}
  else if(kind==='unlock'){unlocked=true;persist(true);mode='online';page=savedPages.online;$('#sheet').close();render();}
  else if(kind==='relock')modal('恢复纯本地？',`<p>隐藏切换入口，停止在线任务。在线收藏和来源配置保留，下次主动开启后恢复。</p><div class="actions">${btn('确认恢复','locked','primary')}${btn('取消','close')}</div>`);
  else if(kind==='locked'){unlocked=false;persist(false);mode='local';page='设置';$('#sheet').close();render();notify('已恢复纯本地');}
  else if(kind==='theme')document.body.classList.toggle('dark');
  else if(kind==='close')$('#sheet').close();
}
document.addEventListener('click',e=>{const el=e.target.closest('[data-action]');if(el)action(el.dataset.action);});
$('#close').onclick=()=>$('#sheet').close();
$('#theme').onclick=()=>action('theme');
$('#empty').onclick=()=>{empty=!empty;$('#empty').textContent=empty?'恢复演示曲库':'查看空曲库';render();};
$('#layout').onchange=e=>{layout=e.target.value;render();};
document.addEventListener('input',e=>{if(e.target.id==='search'){query=e.target.value;$('#results').innerHTML=results();}});
render();
