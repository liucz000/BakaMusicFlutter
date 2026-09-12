// LX 2.0 host contract; track conversion is the upstream BakaMusic adapter.
(function () {
  const info = parseLxScriptInfo(__pluginCode, __pluginName);
  let handler, initialized = false;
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
      if (event === 'updateAlert') { console.info('LX update:', JSON.stringify(data)); return Promise.resolve(); }
      if (event !== 'inited' || initialized) throw new Error('Invalid LX initialization event');
      for (const source of ['kw','kg','tx','wy','mg']) {
        const d = data && data.sources && data.sources[source];
        if (!d || !Array.isArray(d.actions) || !d.actions.includes('musicUrl')) continue;
        const qualities = [...new Set((d.qualitys || d.qualities || []).filter(q => lxQualityOrder.includes(q)))];
        if (qualities.length) sources[source] = {actions:['musicUrl'], qualities};
      }
      if (!Object.keys(sources).length) throw new Error('LX has no musicUrl sources');
      initialized = true;
      return Promise.resolve();
    },
    request(url, options, callback) {
      if (!/^https?:\/\//i.test(url) || typeof callback !== 'function') throw new Error('Invalid LX request');
      options = options || {};
      let cancelled = false;
      let data = options.body;
      let headers = {...options.headers};
      if (options.form) {
        data = require('qs').stringify(options.form);
        headers['Content-Type'] = 'application/x-www-form-urlencoded';
      }
      require('axios').request({url, method: options.method || 'get', data, headers,
        timeout: Math.min(options.timeout || 15000, 60000),
        responseType: options.binary ? 'arraybuffer' : undefined,
        validateStatus: () => true,
      }).then(r => {
        if (cancelled) return;
        const body = options.binary ? B.from(r.data) : r.data;
        callback(null, {statusCode:r.status, headers:r.headers, body}, body);
      }, e => { if (!cancelled) callback(e, null, null); });
      return () => { cancelled = true; };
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
  globalThis.__finishLx = () => {
    if (!initialized || typeof handler !== 'function') throw new Error('LX initialization or request handler missing');
    module.exports = {
      platform: info.name, version: info.version, author: info.author,
      description: info.description, kind: 'lx', sources,
      async getMediaSource(track, quality, source) {
        if (!sources[source] || !sources[source].qualities.includes(quality)) throw new Error('LX quality unsupported: '+quality);
        const result = await handler({source, action:'musicUrl', info:{type:quality,musicInfo:toLxMusicInfo(source,replaceLxMusicQualities({...track}, sources[source].qualities, true))}});
        const value = typeof result === 'string' ? {url:result} : result;
        if (!value || !/^https?:\/\//i.test(value.url || '')) throw new Error('LX returned an invalid media URL');
        return value;
      },
    };
  };
})();
