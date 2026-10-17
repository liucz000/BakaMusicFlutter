const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const { createRequire } = require('node:module');

const args = process.argv.slice(2).filter(arg => arg !== '--live');
const root = args[0];
if (!root) throw Error('Usage: node scripts/check_hot_search_plugin_contracts.cjs PLUGIN_DIRECTORY [VKEY_DIRECTORY] [QISHUI_FILE] [--live]');
const pluginRequire = createRequire(path.resolve(root, '../package.json'));
const live = process.argv.includes('--live');
const providers = {
  wy: { version: '1.1.3', field: 'searchWord', endpoint: '/eapi/search/chart/detail', method: 'post', body: list => ({ code: 200, data: { itemList: list } }) },
  qq: { version: '1.1.8', field: 'query', endpoint: '/cgi-bin/musicu.fcg', method: 'post', body: list => ({ code: 0, hotkey: { code: 0, data: { vec_hotkey: list } } }) },
  kw: { version: '1.1.5', field: 'key', endpoint: '/hotword.s', method: 'get', body: list => ({ status: 'ok', tagvalue: list }) },
  kg: { version: '1.1.5', field: 'keyword', endpoint: '/api/v3/search/hot_tab', method: 'get', body: list => ({ errcode: 0, data: { list: [{ keywords: list }, null, {}] } }) },
  mg: { version: '1.3.3', field: 'word', endpoint: '/music_search/v3/search/hotword', method: 'get', body: list => ({ code: '000000', data: { hotwords: [{ hotwordList: list }] } }) },
  bilibili: { version: '2.1.0', field: 'keyword', endpoint: '/x/web-interface/wbi/search/square', method: 'get', body: list => ({ code: 0, data: { trending: { list } } }) },
  qishui: { version: '3.3.0', field: 'keyword', endpoint: '/luna/search-block', method: 'post', body: list => ({ status_info: {}, search_chart_block: { charts: [{ content: list }, null, {}] } }) },
};
const targets = Object.keys(providers).map(provider => ({ provider, file: path.join(root, provider + '.js') }));
if (args[1]) {
  for (const [provider, name, version] of [['qq', 'qq - l1.js', '1.1.6'], ['qq', 'qq - l2.js', '1.1.6'], ['kw', 'kw.js', '2.2.0'], ['qishui', '汽水音乐[K].js', '4.0.1']]) {
    targets.push({ provider, file: path.join(args[1], name), version });
  }
}
if (args[2]) targets.push({ provider: 'qishui', file: args[2], version: '3.3.0' });
const cryptoValue = { toString: () => 'fixture', ciphertext: { toString: () => 'fixture' } };
const cryptoJs = {
  enc: { Utf8: { parse: value => value }, Hex: {}, Base64: { parse: value => value } },
  mode: { CBC: {}, ECB: {} }, pad: { Pkcs7: {} },
  AES: { encrypt: () => cryptoValue }, MD5: () => cryptoValue, SHA256: () => cryptoValue,
};
function loadPlugin(file, axios, useRealCrypto = false) {
  axios.default = axios;
  const module = { exports: {} };
  const context = {
    module, exports: module.exports, Buffer, URL, URLSearchParams, setTimeout, clearTimeout,
    console: { log() {}, warn() {}, error() {} },
    UPDATE_URL: 'https://plugin.test/update.js', API_URL: 'https://api.test/', API_KEY: 'fixture',
    env: { getUserVariables: () => ({}), getItem: async () => null, setItem: async () => {} },
    require(name) {
      if (name === 'axios') return axios;
      if (name === 'crypto-js') return useRealCrypto ? pluginRequire(name) : cryptoJs;
      if (name === 'big-integer') return () => ({ modPow: () => ({ toString: () => '1' }) });
      if (name === 'qs') return { stringify: value => new URLSearchParams(value).toString() };
      if (name === 'he') return { decode: value => value.replace(/&amp;/g, '&') };
      if (['crypto', 'buffer'].includes(name)) return require('node:' + name);
      return {};
    },
  };
  vm.runInNewContext(fs.readFileSync(file, 'utf8'), context, { filename: file, timeout: 5000 });
  return module.exports;
}
function assertRequest(provider, request) {
  const spec = providers[provider];
  const url = new URL(request.url);
  assert.equal(url.protocol, 'https:');
  assert.equal(url.pathname, spec.endpoint);
  assert.equal(request.method, spec.method);
  assert.equal(request.config.timeout, 10000);
  if (provider === 'qq') {
    assert.equal(request.data.hotkey.method, 'GetHotkeyForQQMusicPC');
    assert.equal(request.data.hotkey.module, 'tencent_musicsoso_hotkey.HotkeyService');
    assert.equal(request.config.headers.Referer, 'https://y.qq.com/portal/player.html');
  }
  if (provider === 'wy') assert.ok(new URLSearchParams(request.data).get('params'));
  if (provider === 'kg') assert.equal(request.config.headers['x-router'], 'msearch.kugou.com');
  if (provider === 'qishui') {
    assert.deepEqual(Array.from(request.data.includes), ['search_chart']);
    assert.equal(JSON.parse(request.data.ab_param).search_chart, 2);
    for (const name of ['device_id', 'iid', 'cdid', '_rticket']) assert.equal(request.config.params[name], undefined);
    for (const name of ['Cookie', 'Authorization', 'x-gorgon', 'x-argus', 'x-ladon', 'x-ss-stub']) assert.equal(request.config.headers[name], undefined);
  }
}
async function checkTarget(target) {
  const { provider, file } = target;
  const spec = providers[provider];
  let body;
  let failure;
  const requests = [];
  const request = async (method, url, data, config) => {
    requests.push({ method, url, data, config });
    if (failure) throw failure;
    return { status: 200, data: body };
  };
  const axios = Object.assign(async config => request(config.method, config.url, config.data, config), {
    get: (url, config) => request('get', url, undefined, config),
    post: (url, data, config) => request('post', url, data, config),
    defaults: {}, create() { return this; },
  });
  const plugin = loadPlugin(file, axios);
  assert.equal(typeof plugin.getHotSearch, 'function', file);
  assert.equal(plugin.version, target.version ?? spec.version, file + ' release version');
  const item = word => ({ [spec.field]: word, resourceType: 'song', behavior: 'search' });
  const list = [item(' 晚风 '), null, {}, item(''), item('   '), item(42), item('晚风'), item('夏天')];
  if (provider === 'mg') list.unshift({ word: 'not a song', resourceType: 'album' });
  if (provider === 'qishui') {
    list.unshift({ keyword: 'not a search', behavior: 'deeplink' });
    list.unshift({ keyword: 'not an explicit search' });
  }
  body = spec.body(list);
  assert.deepEqual(Array.from(await plugin.getHotSearch()), ['晚风', '夏天'], file);
  assertRequest(provider, requests.at(-1));
  body = spec.body(Array.from({ length: 40 }, (_, index) => item('word ' + index)));
  const capped = Array.from(await plugin.getHotSearch());
  assert.equal(capped.length, 30);
  assert.equal(capped[29], 'word 29');
  body = spec.body([]);
  assert.deepEqual(Array.from(await plugin.getHotSearch()), []);
  const malformedList = provider === 'kg' ? { errcode: 0, data: { list: null } }
    : provider === 'qishui' ? { search_chart_block: { charts: null } } : spec.body(null);
  for (const invalid of [null, '<html>gateway error</html>', {}, malformedList]) {
    body = invalid;
    await assert.rejects(() => plugin.getHotSearch(), /热搜加载失败/);
  }
  body = { ...spec.body([item('must not leak')]), code: -1, errcode: -1, status: 'fail', status_code: 1 };
  await assert.rejects(() => plugin.getHotSearch(), /热搜加载失败/);
  if (provider === 'qq') {
    body = spec.body([item('must not leak')]);
    body.hotkey.code = 1;
    await assert.rejects(() => plugin.getHotSearch(), /热搜加载失败/);
  }
  if (provider === 'kg') {
    body = spec.body([item('A &amp; B'), item('A & B')]);
    assert.deepEqual(Array.from(await plugin.getHotSearch()), ['A & B']);
  }
  failure = new Error('fixture transport timeout');
  await assert.rejects(() => plugin.getHotSearch(), error => error === failure);
  failure = null;
  body = spec.body([item('刷新结果')]);
  assert.deepEqual(Array.from(await plugin.getHotSearch()), ['刷新结果']);
  console.log(path.basename(file) + ': contract passed');
}
async function main() {
  for (const target of targets) await checkTarget(target);
  console.log(targets.length + ' hot-search plugin contracts passed (mock HTTP).');
  if (!live) return;
  let failed = 0;
  for (const target of targets) {
    try {
      const plugin = loadPlugin(target.file, pluginRequire('axios'), true);
      const words = Array.from(await plugin.getHotSearch());
      assert.ok(words.length > 0, 'empty response');
      console.log(path.basename(target.file) + ': live ' + words.length + ' words');
    } catch (error) {
      failed++;
      console.error(path.basename(target.file) + ': live failed: ' + error.message);
    }
  }
  if (failed) process.exitCode = 1;
}
main().catch(error => { console.error(error); process.exitCode = 1; });
