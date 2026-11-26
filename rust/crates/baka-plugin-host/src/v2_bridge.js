// Minimal entry bridge. No Buffer, axios, LX, DOM or compatibility packages.
globalThis.__baka_call_entry = async function(name,args) {
  if (!name.startsWith('v2:')) throw new Error('lean V2 host requires V2 dispatch');
  const result = await __baka_v2_dispatch(name.slice(3),args[0] || {});
  if (name === 'v2:lyrics.get' && result && typeof result === 'object') {
    for (const key of ['rawLrc','translation','romanization']) {
      if (typeof result[key] === 'string') result[key] = __baka.lyric_decode(result[key]);
    }
    try {
      Object.assign(result,JSON.parse(__baka.lyric_parse(result.rawLrc || '',result.translation || null,result.romanization || null,args[0]?.entity?.artist || null)));
      result.parserBackend='rust'; result.decryptBackend='rust';
    } catch (error) { result.parseError=String(error); }
  }
  return JSON.stringify(result === undefined ? null : result);
};
