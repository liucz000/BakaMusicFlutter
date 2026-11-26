// V2 exposes native services without requiring compatibility/npm modules.
globalThis.__baka_v2_install = function (plugin) {
  const m = plugin.manifest;
  if (!m || m.apiVersion !== 2) throw new Error('unsupported plugin apiVersion');
  if (typeof m.id !== 'string' || m.id.length > 128 || !/^[a-z][a-z0-9-]*(\.[a-z][a-z0-9-]*)+$/.test(m.id)) throw new Error('invalid V2 manifest id');
  if (typeof m.name !== 'string' || !m.name.trim() || m.name.length > 128) throw new Error('invalid V2 manifest name');
  if (typeof m.version !== 'string' || !/^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$/.test(m.version)) throw new Error('invalid V2 manifest version');
  const prerelease = m.version.split('+')[0].split('-').slice(1).join('-');
  if (prerelease && prerelease.split('.').some(part => /^\d+$/.test(part) && part.length > 1 && part[0] === '0')) throw new Error('invalid V2 manifest version');
  const mapping = {
    search: ['search'], 'entities.get': ['getMusicInfo','getArtistInfo'],
    'collections.get': ['getCollectionInfo'],
    'collections.members': ['getAlbumInfo','getMusicSheetInfo','getArtistWorks','getTopListDetail'],
    'discovery.charts': ['getTopLists'], 'discovery.chartTags': ['getTopListTags'],
    'discovery.playlistTags': ['getRecommendSheetTags'], 'discovery.playlists': ['getRecommendSheetsByTag'],
    'discovery.hotSearch': ['getHotSearch','getHotSearches','getHotSearchList','getHotSearchWords'],
    'discovery.recommendations': ['getRecommendations'], 'discovery.daily': ['getDailyRecommendations'],
    'media.resolve': ['getMediaSource'], 'media.video': ['getMvSource'], 'media.license': ['getAppleMusicKey','__amHlsKeyCallback'],
    'lyrics.get': ['getLyric'], 'comments.list': ['getMusicComments'],
    'links.resolve': ['importMusicSheet','importMusicItem','importAlbum','importArtist'], 'links.share': ['getMusicDetailPageUrl'],
    'recognition.identify': ['recognize','recognizeMusic'],
    'discovery.similar':['getSimilarMusic'],'discovery.searchSuggestions':['getSearchSuggestions'],
    'auth.login': ['login'], 'auth.callback': ['handleAuthCallback','onAuthCallback'], 'auth.logout': ['logout'], 'auth.status': ['getLoginStatus']
  };
  if (!Array.isArray(m.capabilities) || new Set(m.capabilities).size !== m.capabilities.length) throw new Error('invalid V2 capabilities');
  const handlers = Object.create(null);
  for (const cap of m.capabilities) {
    if (!Object.prototype.hasOwnProperty.call(mapping, cap)) throw new Error('unknown V2 capability: ' + cap);
    let owner = plugin.handlers;
    const parts = cap.split('.');
    for (let i=0;i<parts.length-1;i++) owner = owner && owner[parts[i]];
    const fn = owner && owner[parts[parts.length-1]];
    if (typeof fn !== 'function') throw new Error('missing V2 handler: ' + cap);
    handlers[cap] = fn.bind(owner);
  }
  const storage = (operation, ...args) => {
    const fn = __baka['storage_' + operation];
    if (typeof fn !== 'function') return Promise.reject(new Error('plugin storage is not configured'));
    return fn(...args);
  };
  const aes = (operation, o) => __baka[operation](o.mode, o.keyHex, o.ivHex || '', o.dataHex, o.padding || 'pkcs7');
  const sdk = Object.freeze({
    http: Object.freeze({async request(o) {
      if (!o || typeof o.url !== 'string') throw new Error('HTTP url required');
      const r = JSON.parse(await __baka.http(JSON.stringify({url:o.url,method:o.method || 'GET',headers:o.headers || {},body:o.body,body_hex:o.bodyHex,timeout_ms:o.timeoutMs,want_bytes:o.responseType === 'bytes',want_text:o.responseType === 'text',max_redirects:o.maxRedirects})));
      if (r.kind === 'error') throw new Error(r.message || r.data || 'HTTP request failed');
      let body = r.data;
      if ((o.responseType === 'json' || (!o.responseType && r.kind === 'json')) && typeof body === 'string') body = JSON.parse(body);
      return {status:r.status,headers:r.headers,body};
    }}),
    bytes: Object.freeze({encode:(value,encoding='utf8')=>__baka.bytes_encode(value,encoding),decode:(hex,encoding='utf8')=>__baka.bytes_decode(hex,encoding),decompress:(hex,format='zlib')=>{if(format!=='zlib')throw new Error('unsupported compression');return __baka.inflate_zlib(hex,false);}}),
    text: Object.freeze({decodeHtml:value=>__baka.html_decode(value)}),
    crypto: Object.freeze({hash(algorithm,dataHex) { if (!['md5','sha1','sha256','sm3'].includes(algorithm)) throw new Error('unsupported hash'); return __baka[algorithm](dataHex); },hmacSha256:(keyHex,dataHex)=>__baka.hmac_sha256(keyHex,dataHex),randomBytes:n=>__baka.random_bytes(n),aesEncrypt:o=>aes('aes_encrypt',o),aesDecrypt:o=>aes('aes_decrypt',o)}),
    storage: Object.freeze({get:key=>storage('get',key),set:(key,value)=>{if(typeof value !== 'string') throw new Error('storage value must be a string');return storage('set',key,value);},remove:key=>storage('remove',key)}),
    settings: Object.freeze({...globalThis.env}),
    log: Object.freeze({debug:console.debug,info:console.info,warn:console.warn,error:console.error})
  });
  const manifest = Object.freeze({...m,capabilities:Object.freeze([...m.capabilities])});
  const facade = {...m,manifest,platform:m.id,name:m.name,version:m.version,kind:'native'};
  for (const cap of m.capabilities) for (const name of mapping[cap]) facade[name] = function () { throw new Error('V2 requires native dispatch'); };
  globalThis.__baka_v2_dispatch = async (cap,request) => {
    if (!Object.prototype.hasOwnProperty.call(handlers,cap)) throw new Error('unsupported V2 capability: ' + cap);
    return await handlers[cap](request,sdk);
  };
  return facade;
};
