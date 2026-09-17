// LX 2.0 host contract; track conversion is the upstream BakaMusic adapter.
(function () {
  const info = parseLxScriptInfo(__pluginCode, __pluginName);
  let handler, initialized = false;
  let updateAlertSent = false;
  let resolveInitialization;
  const initialization = new Promise(resolve => { resolveInitialization = resolve; });
  let requestSequence = 0;
  const sources = {};
  const B = require('buffer').Buffer;
  const C = require('crypto-js');
  const bytes = value => B.from(value);
  const hex = value => bytes(value).toString('hex');
  const api = {
    version: '2.0.0', env: 'desktop',
    currentScriptInfo: Object.freeze({...info, rawScript: __pluginCode}),
    EVENT_NAMES: Object.freeze({request:'request', inited:'inited', updateAlert:'updateAlert', showConfigView:'showConfigView'}),
    on(event, fn) {
      if (!['request', 'showConfigView'].includes(event) || typeof fn !== 'function') throw new Error('Invalid LX handler');
      // Configuration views are an optional extension. There is no host UI to
      // invoke them yet; accepting registration must not replace the URL handler.
      if (event === 'request') handler = fn;
      return Promise.resolve();
    },
    send(event, data) {
      // Do not log view data: it can contain API keys and other user settings.
      if (event === 'showConfigView') return Promise.resolve();
      if (event === 'updateAlert') {
        if (updateAlertSent) return Promise.resolve();
        updateAlertSent = true;
        if (!data || typeof data !== 'object' || Array.isArray(data)) return Promise.resolve();
        const log = typeof data.log === 'string' ? data.log.slice(0,1024) : undefined;
        const updateUrl = typeof data.updateUrl === 'string' ? data.updateUrl.trim().slice(0,8192) : undefined;
        if (log || updateUrl) __baka.lx_update_alert(JSON.stringify({log,updateUrl}));
        return Promise.resolve();
      }
      if (event !== 'inited' || initialized) throw new Error('Invalid LX initialization event');
      if (!data || typeof data !== 'object' || Array.isArray(data) ||
          !data.sources || typeof data.sources !== 'object' || Array.isArray(data.sources)) {
        throw new Error('LX plugin sources are invalid');
      }
      for (const source of ['kw','kg','tx','wy','mg']) {
        const d = data.sources[source];
        // Keep accepting legacy mobile declarations without type, but never
        // treat an explicitly non-music source as a musicUrl provider.
        if (!d || typeof d !== 'object' || Array.isArray(d) ||
            (d.type !== undefined && d.type !== 'music') ||
            !Array.isArray(d.actions) || !d.actions.includes('musicUrl')) continue;
        const declared = Array.isArray(d.qualitys) ? d.qualitys : d.qualities;
        const qualities = Array.isArray(declared)
          ? [...new Set(declared.filter(q => typeof q === 'string' && lxQualityOrder.includes(q)))] : [];
        if (qualities.length) sources[source] = {actions:['musicUrl'], qualities};
      }
      if (!Object.keys(sources).length) throw new Error('LX has no musicUrl sources');
      initialized = true;
      resolveInitialization();
      return Promise.resolve();
    },
    request(url, options, callback) {
      if (typeof url !== 'string' || typeof callback !== 'function') throw new Error('Invalid LX request');
      options = options && typeof options === 'object' ? options : {};
      if (options.headers != null && (typeof options.headers !== 'object' || Array.isArray(options.headers))) {
        throw new Error('LX request headers are invalid');
      }
      const fields = v => v && typeof v === 'object' ? Object.entries(v).map(([k,v]) => [k,String(v)]) : null;
      const form = fields(options.form), formData = form ? null : fields(options.formData);
      const headers = {};
      for (const [key,value] of Object.entries(options.headers || {})) {
        if (!['string','number','boolean'].includes(typeof value)) throw new Error('LX request header is invalid');
        headers[key] = String(value);
      }
      let body = null, bodyHex = null;
      if (!form && !formData && options.body != null) {
        if (options.body instanceof Uint8Array || options.body instanceof ArrayBuffer) bodyHex = hex(options.body);
        else if (typeof options.body === 'string') body = options.body;
        else {
          body = JSON.stringify(options.body);
          if (!Object.keys(headers).some(k => k.toLowerCase() === 'content-type')) headers['Content-Type'] = 'application/json';
        }
      }
      const config = JSON.stringify({url, method: typeof options.method === 'string' ? options.method.toLowerCase() : 'get',
        headers, body, body_hex:bodyHex, form, form_data:formData,
        timeout_ms: typeof options.timeout === 'number' && options.timeout > 0
          ? Math.max(1, Math.floor(Math.min(options.timeout, 60000))) : 15000});
      __baka.lx_http_validate(config);
      const id = ++requestSequence;
      const binary = options.binary === true;
      __baka.lx_http(id, config).then(text => {
        const response = JSON.parse(text);
        if (response.error) {
          const error = new Error(response.error);
          if (response.code) error.code = response.code;
          callback(error, null, null);
          return;
        }
        const raw = B.from(response.raw, 'hex');
        // Desktop parses JSON even without a JSON content-type, and retains
        // malformed JSON as text rather than reporting a transport failure.
        const rawBody = binary ? raw : raw.toString('utf8');
        let body = rawBody;
        if (!binary) { try { body = JSON.parse(rawBody); } catch (_) {} }
        callback(null, {...response, raw, bytes:raw.length, body}, body);
      }).catch(error => console.error('LX request callback failed:', error.message));
      return () => __baka.lx_http_cancel(id);
    },
    utils: {
      buffer: {from: (v,e) => B.from(v,e), bufToString: (v,e='utf8') => B.from(v).toString(e)},
      crypto: {
        rsaEncrypt: (value, pem) => {
          // SPKI and PKCS#1 public keys; LX uses raw RSA_NO_PADDING.
          const der = B.from(pem.replace(/-----[^-]+-----/g,'').replace(/\s/g,''), 'base64');
          function tlv(start) {
            const tag = der[start++]; let length = der[start++];
            if (length & 128) { const count = length & 127; length = 0;
              if (count > 4) throw new Error('Invalid RSA key');
              for(let i=0;i<count;i++) length = length*256+der[start++];
            }
            if (start+length > der.length) throw new Error('Invalid RSA key');
            return {tag,start,end:start+length};
          }
          const outer = tlv(0); let n = tlv(outer.start);
          if (n.tag === 48) { const bit = tlv(n.end); const seq = tlv(bit.start+1); n = tlv(seq.start); }
          if (n.tag !== 2) throw new Error('Invalid RSA modulus');
          const e = tlv(n.end);
          const modulusHex = der.slice(n.start,n.end).toString('hex').replace(/^00/,'');
          const size = modulusHex.length/2;
          const input = bytes(value);
          if(input.length > size) throw new Error('RSA input too large');
          const modulus = BigInt('0x'+modulusHex);
          let exponent = BigInt('0x'+der.slice(e.start,e.end).toString('hex'));
          let base = input.length ? BigInt('0x'+input.toString('hex')) : 0n, out = 1n;
          if (base >= modulus) throw new Error('RSA input exceeds modulus');
          while(exponent > 0n) { if(exponent & 1n) out=out*base%modulus; base=base*base%modulus; exponent >>= 1n; }
          return B.from(out.toString(16).padStart(size*2,'0'), 'hex');
        },
        md5: v => C.MD5(v).toString(),
        randomBytes: n => B.from(__baka.random_bytes(n), 'hex'),
        aesEncrypt: (v, mode, key, iv) => {
          if (!/^aes-(128|192|256)-(cbc|ecb)$/.test(mode)) throw new Error('Unsupported AES mode: '+mode);
          return B.from(__baka.aes_encrypt(mode.endsWith('cbc')?'cbc':'ecb', hex(key), iv == null ? '' : hex(iv), hex(v), 'pkcs7'), 'hex');
        },
      },
      zlib: {inflate: async v => B.from(require('pako').inflate(B.from(v))),
        deflate: async v => B.from(__baka.deflate_zlib(hex(v)), 'hex')},
    },
  };
  globalThis.lx = Object.freeze(api);
  globalThis.window = globalThis;
  globalThis.self = globalThis;
  globalThis.global = globalThis;
  globalThis.__finishLx = () => {
    if (!initialized || typeof handler !== 'function') throw new Error('LX initialization or request handler missing');
    module.exports = {
      platform: info.name, version: info.version, author: info.author,
      description: info.description, homepage: info.homepage, kind: 'lx', sources,
      async getMediaSource(track, quality, source) {
        if (!sources[source] || !sources[source].qualities.includes(quality)) throw new Error('LX quality unsupported: '+quality);
        const result = await handler.call(api, {source, action:'musicUrl', info:{type:quality,musicInfo:toLxMusicInfo(source,replaceLxMusicQualities({...track}, sources[source].qualities, true))}});
        const value = typeof result === 'string' ? {url:result} : result;
        if (!value || typeof value.url !== 'string' || value.url.length > 8192) throw new Error('LX returned an invalid media URL');
        const url = new URL(value.url);
        if (!['http:','https:'].includes(url.protocol) || !url.hostname) throw new Error('LX returned an invalid media URL');
        return {...value, url:url.href};
      },
    };
  };
  module.exports.__lxInitialize = async () => {
    await initialization;
    __finishLx();
  };
})();
