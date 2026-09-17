//! The JS-side shims, evaluated once per plugin context before the script.
//!
//! Everything here exists because one of the six harvested scripts calls it.
//! The inventory (see `shim/mod.rs`) is the audit trail; if a shim stops
//! having a user, remove it together with its caller.
//!
//! # The whole file is one IIFE, and that is load-bearing
//!
//! Top-level `const`/`class` in a global eval land in the realm's *global
//! lexical environment*, which is shared by every later script in the
//! context. The scripts declare their own `const qs = require("qs")`, `const
//! Buffer`, `const bigInt`, ... — a lexical `const qs` from our shim would
//! make those declarations a SyntaxError. That is exactly the redeclaration
//! collision MusicFree recorded as a Hermes bug (env/process passed as
//! function parameters colliding with a plugin's own `let`).
//!
//! So every shim name lives in this closure, and the globals we must provide
//! (`require`, `Buffer`, `setTimeout`, ...) are set as `globalThis`
//! *properties*, which a script's own `const` legally shadows.

/// Evaluated after the Rust natives are installed on `__baka`.
///
/// Hex strings are the boundary encoding for binary data: the JS side keeps
/// WordArrays and Buffers as Uint8Arrays, the Rust natives take and return
/// hex. Plugin-sized payloads make the copy cost irrelevant, and it keeps
/// every primitive debuggable from both sides.
pub const SHIM_JS: &str = r##"
(function () {
"use strict";

// ---------------------------------------------------------------- bytes ---

function __bytesToHex(u8) {
  let s = "";
  for (let i = 0; i < u8.length; i++) s += u8[i].toString(16).padStart(2, "0");
  return s;
}

function __hexToBytes(hex) {
  const out = new Uint8Array(hex.length >> 1);
  for (let i = 0; i < out.length; i++) out[i] = parseInt(hex.substr(i * 2, 2), 16);
  return out;
}

// escape/unescape (Annex B, present in QuickJS) round-trip UTF-8 through a
// binary string. Implemented here instead of TextEncoder so the same helper
// backs both the CryptoJS Utf8 codec and the global TextEncoder.
function __utf8Encode(str) {
  const bin = unescape(encodeURIComponent(str));
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i) & 0xff;
  return out;
}

function __utf8Decode(bytes) {
  let bin = "";
  for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
  return decodeURIComponent(escape(bin));
}

const __B64_CHARS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
function __b64encode(bytes) {
  let out = "";
  for (let i = 0; i < bytes.length; i += 3) {
    const b0 = bytes[i];
    const b1 = i + 1 < bytes.length ? bytes[i + 1] : 0;
    const b2 = i + 2 < bytes.length ? bytes[i + 2] : 0;
    out += __B64_CHARS[b0 >> 2];
    out += __B64_CHARS[((b0 & 3) << 4) | (b1 >> 4)];
    out += i + 1 < bytes.length ? __B64_CHARS[((b1 & 15) << 2) | (b2 >> 6)] : "=";
    out += i + 2 < bytes.length ? __B64_CHARS[b2 & 63] : "=";
  }
  return out;
}

function __b64decode(str) {
  const clean = String(str).replace(/[^A-Za-z0-9+/]/g, "");
  const len = clean.length;
  const out = new Uint8Array(Math.floor((len * 3) / 4));
  let o = 0;
  for (let i = 0; i < len; i += 4) {
    const c0 = __B64_CHARS.indexOf(clean[i]);
    const c1 = __B64_CHARS.indexOf(clean[i + 1]);
    const c2 = i + 2 < len ? __B64_CHARS.indexOf(clean[i + 2]) : -1;
    const c3 = i + 3 < len ? __B64_CHARS.indexOf(clean[i + 3]) : -1;
    out[o++] = (c0 << 2) | (c1 >> 4);
    if (c2 >= 0) out[o++] = ((c1 & 15) << 4) | (c2 >> 2);
    if (c3 >= 0) out[o++] = ((c2 & 3) << 6) | c3;
  }
  return out.subarray(0, o);
}

// ------------------------------------------------------------- CryptoJS ---

class WordArray {
  constructor(bytes) { this.bytes = bytes; }
  toString(enc) {
    if (enc === undefined || enc === CryptoJS.enc.Hex) return __bytesToHex(this.bytes);
    if (enc === CryptoJS.enc.Base64) return __b64encode(this.bytes);
    if (enc === CryptoJS.enc.Utf8) return __utf8Decode(this.bytes);
    if (enc === CryptoJS.enc.Latin1) {
      let s = "";
      for (let i = 0; i < this.bytes.length; i++) s += String.fromCharCode(this.bytes[i]);
      return s;
    }
    return __bytesToHex(this.bytes);
  }
}

class CipherParams {
  constructor(ciphertext) { this.ciphertext = new WordArray(ciphertext); }
  // crypto-js CipherParams.toString() defaults to the OpenSSL formatter;
  // with WordArray keys there is no salt, so it is just Base64 of ciphertext.
  toString() { return __b64encode(this.ciphertext.bytes); }
}

function __waBytes(msg) {
  if (typeof msg === "string") return __utf8Encode(msg);
  if (msg instanceof WordArray) return msg.bytes;
  if (msg instanceof Uint8Array) return msg;
  throw new TypeError("crypto-js shim: unsupported message type");
}

const CryptoJS = {
  enc: {
    Utf8: { parse: (s) => new WordArray(__utf8Encode(String(s))), stringify: (wa) => __utf8Decode(wa.bytes) },
    Hex: { parse: (s) => new WordArray(__hexToBytes(String(s))), stringify: (wa) => __bytesToHex(wa.bytes) },
    Base64: { parse: (s) => new WordArray(__b64decode(String(s))), stringify: (wa) => __b64encode(wa.bytes) },
    Latin1: {
      parse: (s) => {
        const out = new Uint8Array(s.length);
        for (let i = 0; i < s.length; i++) out[i] = s.charCodeAt(i) & 0xff;
        return new WordArray(out);
      },
      stringify: (wa) => {
        let s = "";
        for (let i = 0; i < wa.bytes.length; i++) s += String.fromCharCode(wa.bytes[i]);
        return s;
      },
    },
  },
  MD5: (msg) => new WordArray(__hexToBytes(__baka.md5(__bytesToHex(__waBytes(msg))))),
  SHA1: (msg) => new WordArray(__hexToBytes(__baka.sha1(__bytesToHex(__waBytes(msg))))),
  SHA256: (msg) => new WordArray(__hexToBytes(__baka.sha256(__bytesToHex(__waBytes(msg))))),
  HmacSHA256: (msg, key) =>
    new WordArray(__hexToBytes(__baka.hmac_sha256(__bytesToHex(__waBytes(key)), __bytesToHex(__waBytes(msg))))),
  AES: {
    encrypt(data, key, cfg) {
      if (typeof key === "string") {
        throw new Error("crypto-js shim: passphrase-string keys are unsupported; pass a WordArray key");
      }
      const isCbc = cfg && cfg.mode === CryptoJS.mode.CBC;
      if (isCbc && !cfg.iv) throw new Error("crypto-js shim: CBC without iv");
      const ivHex = isCbc ? __bytesToHex(cfg.iv.bytes) : "";
      const padName = cfg && cfg.padding === CryptoJS.pad.NoPadding ? "none" : "pkcs7";
      const ctHex = __baka.aes_encrypt(
        isCbc ? "cbc" : "ecb",
        __bytesToHex(key.bytes),
        ivHex,
        __bytesToHex(__waBytes(data)),
        padName
      );
      return new CipherParams(__hexToBytes(ctHex));
    },
    decrypt(data, key, cfg) {
      const isCbc = cfg && cfg.mode === CryptoJS.mode.CBC;
      const ivHex = isCbc && cfg.iv ? __bytesToHex(cfg.iv.bytes) : "";
      const padName = cfg && cfg.padding === CryptoJS.pad.NoPadding ? "none" : "pkcs7";
      const ctHex = data instanceof CipherParams
        ? __bytesToHex(data.ciphertext.bytes)
        : __bytesToHex(__waBytes(data));
      const ptHex = __baka.aes_decrypt(
        isCbc ? "cbc" : "ecb",
        __bytesToHex(key.bytes),
        ivHex,
        ctHex,
        padName
      );
      return new WordArray(__hexToBytes(ptHex));
    },
  },
  mode: { ECB: {}, CBC: {} },
  pad: { Pkcs7: {}, NoPadding: {} },
};

// ------------------------------------------------------------ big-integer ---

// wy.js weapi needs exactly: bigInt(str, 16).modPow(exp, mod).toString(16).
// QuickJS has native BigInt; square-and-multiply on top is 10 lines.
function __modPow(base, exp, mod) {
  if (mod === 1n) return 0n;
  let result = 1n;
  base %= mod;
  while (exp > 0n) {
    if (exp & 1n) result = (result * base) % mod;
    base = (base * base) % mod;
    exp >>= 1n;
  }
  return result;
}

class BigIntWrapper {
  constructor(v) { this.v = v; }
  modPow(exp, mod) {
    return new BigIntWrapper(__modPow(this.v, __bigintOf(exp), __bigintOf(mod)));
  }
  toString(radix) { return radix === undefined ? this.v.toString() : this.v.toString(radix); }
}

function __bigintOf(x) {
  if (x instanceof BigIntWrapper) return x.v;
  if (typeof x === "bigint") return x;
  if (typeof x === "number") return BigInt(x);
  if (typeof x === "string") return /^[0-9]+$/.test(x) ? BigInt(x) : BigInt("0x" + x);
  throw new TypeError("big-integer shim: unsupported argument");
}

function bigInt(value, radix) {
  if (radix === 16) return new BigIntWrapper(BigInt("0x" + value));
  return new BigIntWrapper(__bigintOf(value));
}

// -------------------------------------------------------------------- qs ---

const qs = {
  stringify(obj) {
    const parts = [];
    for (const k of Object.keys(obj)) {
      const v = obj[k];
      if (v === undefined) continue;
      parts.push(encodeURIComponent(k) + "=" + encodeURIComponent(v));
    }
    return parts.join("&");
  },
};

// -------------------------------------------------------------------- he ---

const he = { decode: (s) => __baka.html_decode(String(s ?? "")) };

// ----------------------------------------------------------------- dayjs ---

function __dayjsWrap(d) {
  return {
    format(fmt) {
      fmt = fmt || "YYYY-MM-DDTHH:mm:ssZ";
      const pad2 = (n) => (n < 10 ? "0" + n : "" + n);
      const map = {
        YYYY: "" + d.getFullYear(),
        MM: pad2(d.getMonth() + 1),
        DD: pad2(d.getDate()),
        HH: pad2(d.getHours()),
        mm: pad2(d.getMinutes()),
        ss: pad2(d.getSeconds()),
      };
      return fmt.replace(/YYYY|MM|DD|HH|mm|ss/g, (t) => map[t]);
    },
  };
}

const dayjs = Object.assign((inp) => __dayjsWrap(inp === undefined ? new Date() : new Date(inp)), {
  unix: (sec) => __dayjsWrap(new Date(sec * 1000)),
});

// ------------------------------------------------------------------ pako ---

const pako = {
  inflate(bytes, opts) {
    const hex = __bytesToHex(bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes));
    const toStr = !!(opts && opts.to === "string");
    const out = __baka.inflate_zlib(hex, toStr);
    return toStr ? out : __hexToBytes(out);
  },
};

// ---------------------------------------------------------------- buffer ---

class Buffer extends Uint8Array {
  static from(input, enc) {
    if (typeof input === "string") {
      if (enc === "base64") return __fromBytes(__b64decode(input));
      if (enc === "hex") return __fromBytes(__hexToBytes(input));
      return __fromBytes(__utf8Encode(input));
    }
    if (input instanceof Uint8Array) return __fromBytes(new Uint8Array(input));
    if (input instanceof ArrayBuffer) return __fromBytes(new Uint8Array(input));
    if (Array.isArray(input)) {
      const out = new Buffer(input.length);
      for (let i = 0; i < input.length; i++) out[i] = input[i] & 0xff;
      return out;
    }
    throw new TypeError("Buffer.from: unsupported input");
  }
  static isBuffer(x) { return x instanceof Buffer; }
  // MusicFree plugins use this while unpacking media-source metadata (PlayAuth).
  // Keep this as API glue; stream decryption itself remains in baka-crypto.
  static concat(list, totalLength) {
    if (!Array.isArray(list)) throw new TypeError("Buffer.concat: list must be an array");
    if (list.length === 0) return Buffer.alloc(0);
    if (totalLength !== undefined) {
      if (typeof totalLength !== "number") throw new TypeError("Buffer.concat: invalid totalLength type");
      if (!Number.isSafeInteger(totalLength) || totalLength < 0 || totalLength > 0xffffffff)
        throw new RangeError("Buffer.concat: invalid totalLength");
    }
    let length = 0;
    for (const item of list) {
      if (!(item instanceof Uint8Array)) throw new TypeError("Buffer.concat: expected Buffer or Uint8Array");
      length += item.length;
    }
    const out = Buffer.alloc(totalLength === undefined ? length : totalLength);
    let offset = 0;
    for (const item of list) {
      const count = Math.min(item.length, out.length - offset);
      if (count > 0) out.set(item.subarray(0, count), offset);
      offset += count;
    }
    return out;
  }
  static alloc(n, fill) {
    const out = new Buffer(n);
    if (fill !== undefined) out.fill(fill);
    return out;
  }
  slice(a, b) { return Buffer.from(this.subarray(a, b)); }
  toString(enc) {
    enc = enc || "utf8";
    if (enc === "base64") return __b64encode(this);
    if (enc === "hex") return __bytesToHex(this);
    if (enc === "utf8" || enc === "utf-8") return __utf8Decode(this);
    if (enc === "utf16le" || enc === "utf-16le" || enc === "ucs2") {
      let s = "";
      for (let i = 0; i + 1 < this.length; i += 2) s += String.fromCharCode(this[i] | (this[i + 1] << 8));
      return s;
    }
    if (enc === "latin1" || enc === "binary") {
      let s = "";
      for (let i = 0; i < this.length; i++) s += String.fromCharCode(this[i]);
      return s;
    }
    throw new Error("Buffer.toString: unsupported encoding " + enc);
  }
}

function __fromBytes(bytes) {
  const out = new Buffer(bytes.length);
  out.set(bytes);
  return out;
}

class TextEncoderShim {
  encode(str) { return __utf8Encode(String(str)); }
}

// TextDecoder：utf-8 走本地 JS，其余编码（gb18030/gbk，kw 歌词）下沉到
// encoding_rs。decode 的 stream 选项没有脚本用到，不支持即抛错。
class TextDecoderShim {
  constructor(label) {
    const l = String(label || "utf-8").trim().toLowerCase();
    this.__encoding = l;
  }
  decode(bytes) {
    if (bytes == null) return "";
    const u8 = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
    if (this.__encoding === "utf-8" || this.__encoding === "utf8") {
      return __utf8Decode(u8);
    }
    return __baka.text_decode(__bytesToHex(u8), this.__encoding);
  }
}

// --------------------------------------------------------------- cheerio ---

// A pure-JS DOM instead of an HTML parser crate. `scraper`'s documents are
// not Send (non-atomic tendril refcounts), which poisons any host-side arena
// across await points. The scripts' usage is tiny and fixed (see below), so
// this stays deliberately small and loud on anything else.
//
// Selectors actually used by the six scripts: `#__RENDER_DATA__`,
// `.n-minelst`, `.row.J_CopySong`, `p.name`, `p.s-fc4`, `img`, `h2`, `ul`.
// That is: single compound selectors of tag/id/class. Anything else throws.

const __VOID_TAGS = new Set([
  "area", "base", "br", "col", "embed", "hr", "img", "input", "link",
  "meta", "param", "source", "track", "wbr",
]);
const __RAW_TEXT_TAGS = new Set(["script", "style", "textarea", "title"]);

function __parseHtml(html) {
  const root = { tagName: "#document", attrs: {}, children: [] };
  const stack = [root];
  let cur = root;
  let rawTextTag = null;
  let i = 0;
  const n = html.length;

  function pushText(t) {
    if (t) cur.children.push({ tagName: "#text", text: __baka.html_decode(t), attrs: {}, children: [] });
  }

  while (i < n) {
    if (rawTextTag) {
      const close = html.toLowerCase().indexOf("</" + rawTextTag, i);
      if (close === -1) {
        pushText(html.slice(i));
        i = n;
      } else {
        pushText(html.slice(i, close));
        const gt = html.indexOf(">", close);
        i = gt === -1 ? n : gt + 1;
        while (stack.length > 1 && cur.tagName !== rawTextTag) cur = stack.pop();
        if (stack.length > 1) cur = stack.pop();
        rawTextTag = null;
      }
      continue;
    }

    const lt = html.indexOf("<", i);
    if (lt === -1) { pushText(html.slice(i)); break; }
    pushText(html.slice(i, lt));
    i = lt;

    if (html.startsWith("<!--", i)) {
      const end = html.indexOf("-->", i);
      i = end === -1 ? n : end + 3;
      continue;
    }
    if (html.startsWith("<!", i) || html.startsWith("<?", i)) {
      const gt = html.indexOf(">", i);
      i = gt === -1 ? n : gt + 1;
      continue;
    }
    if (html.startsWith("</", i)) {
      const gt = html.indexOf(">", i);
      if (gt === -1) break;
      const name = html.slice(i + 2, gt).trim().toLowerCase();
      for (let s = stack.length - 1; s >= 1; s--) {
        if (stack[s].tagName === name) {
          stack.length = s;
          cur = stack[stack.length - 1];
          break;
        }
      }
      i = gt + 1;
      continue;
    }

    const gt = html.indexOf(">", i);
    if (gt === -1) { pushText(html.slice(i)); break; }
    let tagSrc = html.slice(i + 1, gt);
    let selfClosing = false;
    if (tagSrc.endsWith("/")) { selfClosing = true; tagSrc = tagSrc.slice(0, -1); }
    const nameMatch = tagSrc.match(/^[a-zA-Z][a-zA-Z0-9:_-]*/);
    if (!nameMatch) { pushText("<"); i += 1; continue; }
    const name = nameMatch[0].toLowerCase();

    const attrs = {};
    const attrRe = /([a-zA-Z_:@][a-zA-Z0-9_:.@-]*)(?:\s*=\s*("([^"]*)"|'([^']*)'|([^\s"'>]*)))?/g;
    const attrSrc = tagSrc.slice(name.length);
    let am;
    while ((am = attrRe.exec(attrSrc)) !== null) {
      const key = am[1].toLowerCase();
      const val = am[3] !== undefined ? am[3] : am[4] !== undefined ? am[4] : am[5] !== undefined ? am[5] : "";
      attrs[key] = __baka.html_decode(val);
    }

    const el = { tagName: name, attrs, children: [] };
    cur.children.push(el);
    if (!__VOID_TAGS.has(name) && !selfClosing) {
      stack.push(el);
      cur = el;
      if (__RAW_TEXT_TAGS.has(name)) rawTextTag = name;
    }
    i = gt + 1;
  }
  return root;
}

function __matchCompound(el, sel) {
  if (!el || el.tagName[0] === "#") return false;
  const parts = sel.match(/^([a-zA-Z][a-zA-Z0-9-]*)?((?:[.#][a-zA-Z0-9_-]+)*)$/);
  if (!parts) throw new Error("cheerio shim: unsupported selector `" + sel + "`");
  const tag = parts[1];
  if (tag && tag !== "*" && el.tagName !== tag.toLowerCase()) return false;
  const toks = (parts[2] || "").match(/[.#][a-zA-Z0-9_-]+/g) || [];
  const classes = [];
  for (const t of toks) {
    if (t[0] === ".") {
      classes.push(t.slice(1));
    } else if (el.attrs.id !== t.slice(1)) {
      return false;
    }
  }
  if (classes.length > 0) {
    const cls = (el.attrs.class || "").split(/\s+/);
    for (const c of classes) if (!cls.includes(c)) return false;
  }
  return true;
}

function __descendants(el, out) {
  for (const c of el.children) {
    if (c.tagName[0] !== "#") out.push(c);
    __descendants(c, out);
  }
  return out;
}

const cheerioModule = (function () {
  class Elem {
    constructor(node) { this.__node = node; }
    get tagName() { return this.__node.tagName; }
  }

  class Collection {
    constructor(elems) {
      this.__elems = elems;
      this.length = elems.length;
    }
    [Symbol.iterator]() { return this.__elems[Symbol.iterator](); }
    text() {
      let s = "";
      for (const e of this.__elems) s += __textOf(e.__node);
      return s;
    }
    attr(name) {
      if (this.__elems.length === 0) return undefined;
      const v = this.__elems[0].__node.attrs[String(name).toLowerCase()];
      return v === undefined ? undefined : v;
    }
    children() {
      const out = [];
      for (const e of this.__elems) {
        for (const c of e.__node.children) if (c.tagName[0] !== "#") out.push(new Elem(c));
      }
      return new Collection(out);
    }
    find(sel) {
      const out = [];
      for (const e of this.__elems) {
        for (const d of __descendants(e.__node, [])) {
          if (__matchCompound(d, sel)) out.push(new Elem(d));
        }
      }
      return new Collection(out);
    }
    each(fn) {
      for (let i = 0; i < this.__elems.length; i++) {
        if (fn.call(this.__elems[i], i, this.__elems[i]) === false) break;
      }
      return this;
    }
    map(fn) {
      // cheerio semantics: (index, element), results flattened
      const out = [];
      for (let i = 0; i < this.__elems.length; i++) {
        const r = fn.call(this.__elems[i], i, this.__elems[i]);
        if (r != null) {
          if (Array.isArray(r)) out.push(...r);
          else out.push(r);
        }
      }
      return new Collection(out);
    }
    toArray() { return this.__elems.slice(); }
    first() { return new Collection(this.__elems.slice(0, 1)); }
  }

  function __textOf(node) {
    let s = "";
    for (const c of node.children) {
      if (c.tagName === "#text") s += c.text;
      else s += __textOf(c);
    }
    return s;
  }

  function makeDollar(root) {
    const $ = (selOrElem) => {
      if (selOrElem instanceof Elem) return new Collection([selOrElem]);
      if (selOrElem instanceof Collection) return selOrElem;
      if (typeof selOrElem !== "string") throw new TypeError("cheerio shim: unsupported argument to $");
      return new Collection(__descendants(root, []).filter((d) => __matchCompound(d, selOrElem)).map((d) => new Elem(d)));
    };
    $.load = (html) => makeDollar(__parseHtml(String(html)));
    // Cheerio's loaded API also exposes document-wide text(), not only
    // collection.text(). Kugou album search uses load(highlightedTitle).text().
    $.text = (elements) => elements === undefined
      ? __textOf(root)
      : new Collection(elements instanceof Collection ? elements.__elems : Array.from(elements)).text();
    return $;
  }

  return { load: (html) => makeDollar(__parseHtml(String(html))) };
})();

// ----------------------------------------------------------------- axios ---

const axiosModule = (function () {
  function encodeParam(value) {
    return encodeURIComponent(value)
      .replace(/%3A/gi, ":")
      .replace(/%24/g, "$")
      .replace(/%2C/gi, ",")
      .replace(/%20/g, "+")
      .replace(/%5B/gi, "[")
      .replace(/%5D/gi, "]");
  }

  function serializeParams(params) {
    const parts = [];
    for (const rawKey of Object.keys(params || {})) {
      const rawValue = params[rawKey];
      if (rawValue === null || rawValue === undefined) continue;
      const values = Array.isArray(rawValue) ? rawValue : [rawValue];
      const key = Array.isArray(rawValue) ? rawKey + "[]" : rawKey;
      for (let value of values) {
        if (value === null || value === undefined) continue;
        if (value instanceof Date) value = value.toISOString();
        else if (value && typeof value === "object") value = JSON.stringify(value);
        parts.push(encodeParam(key) + "=" + encodeParam(String(value)));
      }
    }
    return parts.join("&");
  }

  function buildUrl(url, params, paramsSerializer) {
    if (!params) return url;
    let query;
    if (typeof paramsSerializer === "function") query = paramsSerializer(params);
    else if (paramsSerializer && typeof paramsSerializer.serialize === "function")
      query = paramsSerializer.serialize(params);
    else query = serializeParams(params);
    if (!query) return url;
    const hash = url.indexOf("#");
    if (hash !== -1) url = url.slice(0, hash);
    return url + (url.includes("?") ? "&" : "?") + query;
  }

  function fullUrl(config) {
    let url = String(config.url || "");
    const absolute = /^[a-z][a-z\d+.-]*:\/\//i.test(url) || url.startsWith("//");
    if (config.baseURL && !absolute) {
      url = String(config.baseURL).replace(/\/+$/, "") + "/" + url.replace(/^\/+/, "");
    }
    return buildUrl(url, config.params, config.paramsSerializer);
  }

  function request(configOrUrl, maybeConfig) {
    let config;
    if (typeof configOrUrl === "string") {
      config = Object.assign({}, maybeConfig || {}, { url: configOrUrl });
    } else {
      config = Object.assign({}, configOrUrl);
    }
    if (!config.url) return Promise.reject(new Error("axios: url is required"));

    const method = String(config.method || "get").toLowerCase();
    const url = fullUrl(config);

    const headers = {};
    for (const k of Object.keys(config.headers || {})) headers[k.toLowerCase()] = String(config.headers[k]);

    let body = null;
    let bodyHex = null;
    if (config.data !== undefined && config.data !== null) {
      if (typeof config.data === "string") {
        body = config.data;
      } else if (config.data instanceof Uint8Array) {
        bodyHex = __bytesToHex(config.data);
      } else if (config.data instanceof ArrayBuffer) {
        bodyHex = __bytesToHex(new Uint8Array(config.data));
      } else {
        // axios serializes plain objects to JSON regardless of a
        // user-provided content-type header.
        body = JSON.stringify(config.data);
        if (!headers["content-type"]) headers["content-type"] = "application/json";
      }
    }

    const cfg = {
      method,
      url,
      headers,
      body,
      body_hex: bodyHex,
      timeout_ms: config.timeout || 0,
      want_bytes: config.responseType === "arraybuffer",
    };

    return __baka.http(JSON.stringify(cfg)).then((envelopeJson) => {
      const env = JSON.parse(envelopeJson);
      if (env.kind === "error") throw new Error(env.message);

      let data;
      if (env.kind === "bytes") data = __hexToBytes(env.data);
      else if (env.kind === "json") data = JSON.parse(env.data);
      else data = env.data;

      const response = { data, status: env.status, headers: env.headers, config };
      if (env.status < 200 || env.status >= 300) {
        // axios validateStatus default: reject so scripts fall back in catch.
        const err = new Error("Request failed with status code " + env.status);
        err.response = response;
        throw err;
      }
      return response;
    });
  }

  const axios = request;
  axios.request = request;
  axios.get = (url, config) => request(Object.assign({}, config, { method: "get", url }));
  axios.post = (url, data, config) => request(Object.assign({}, config, { method: "post", url, data }));
  axios.getUri = (config) => fullUrl(Object.assign({}, config || {}));
  axios.default = axios;
  return axios;
})();

// --------------------------------------------------------------- globals ---

// Everything below is a globalThis *property*, never a lexical binding, so a
// script's own `const Buffer = ...` (etc.) shadows it instead of colliding.
// See the module doc comment for why this matters.

globalThis.__baka_modules = {
  axios: axiosModule,
  "crypto-js": CryptoJS,
  qs: qs,
  he: he,
  dayjs: dayjs,
  cheerio: cheerioModule,
  pako: pako,
  buffer: { Buffer: Buffer },
  "big-integer": bigInt,
};

globalThis.require = function require(name) {
  const m = globalThis.__baka_modules[name];
  if (m === undefined) throw new Error('require("' + name + '") is not available in this host');
  return m;
};

// Node-compatible timer handles, argument forwarding and cancellation. The
// actual wait/cancel is native; LX loading waits for inited, not for idle().
let timerSequence = 0;
const timers = new Map();
function scheduleTimer(fn, ms, repeat, args) {
  if (typeof fn !== 'function') throw new TypeError('Timer callback must be a function');
  ms = Number(ms);
  ms = !Number.isFinite(ms) || ms < 1 || ms > 2147483647 ? 1 : Math.floor(ms);
  const id = ++timerSequence;
  timers.set(id, true);
  function wait() {
    __baka.timer_wait(id, ms).then(active => {
      if (!active || !timers.has(id)) return;
      if (!repeat) timers.delete(id);
      try { fn(...args); } catch (error) { console.error('Timer callback failed:', error.message); }
      if (repeat && timers.has(id)) wait();
    });
  }
  wait();
  return id;
}
globalThis.setTimeout = (fn, ms, ...args) => scheduleTimer(fn, ms, false, args);
globalThis.setInterval = (fn, ms, ...args) => scheduleTimer(fn, ms, true, args);
globalThis.clearTimeout = globalThis.clearInterval = id => {
  id = Number(id);
  if (timers.delete(id)) __baka.timer_cancel(id);
};

globalThis.btoa = (s) => {
  const u8 = new Uint8Array(s.length);
  for (let i = 0; i < s.length; i++) u8[i] = s.charCodeAt(i) & 0xff;
  return __b64encode(u8);
};
globalThis.atob = (s) => {
  const u8 = __b64decode(String(s));
  let out = "";
  for (let i = 0; i < u8.length; i++) out += String.fromCharCode(u8[i]);
  return out;
};
globalThis.TextEncoder = TextEncoderShim;
globalThis.TextDecoder = TextDecoderShim;
globalThis.Buffer = Buffer;

// Web-standard URLSearchParams, the subset any script plausibly uses:
// record/sequence/string init, append/set/get/has/delete, form-urlencoded
// toString (space becomes '+').
class URLSearchParamsShim {
  constructor(init) {
    this.__params = [];
    if (init === null || init === undefined) {
      // empty
    } else if (typeof init === "string") {
      const s = init.startsWith("?") ? init.slice(1) : init;
      if (s.length > 0) {
        for (const pair of s.split("&")) {
          if (pair.length === 0) continue;
          const eq = pair.indexOf("=");
          const name = eq === -1 ? pair : pair.slice(0, eq);
          const value = eq === -1 ? "" : pair.slice(eq + 1);
          this.__params.push([__formDecode(name), __formDecode(value)]);
        }
      }
    } else if (Array.isArray(init)) {
      for (const pair of init) this.__params.push([String(pair[0]), String(pair[1])]);
    } else {
      for (const key of Object.keys(init)) this.__params.push([String(key), String(init[key])]);
    }
  }
  append(name, value) { this.__params.push([String(name), String(value)]); }
  set(name, value) {
    name = String(name);
    this.__params = this.__params.filter(([k]) => k !== name);
    this.__params.push([name, String(value)]);
  }
  get(name) {
    for (const [k, v] of this.__params) if (k === name) return v;
    return null;
  }
  has(name) { return this.__params.some(([k]) => k === String(name)); }
  delete(name) { this.__params = this.__params.filter(([k]) => k !== String(name)); }
  forEach(fn) { for (const [k, v] of this.__params) fn(v, k, this); }
  entries() { return this.__params[Symbol.iterator](); }
  [Symbol.iterator]() { return this.__params[Symbol.iterator](); }
  toString() {
    return this.__params
      .map(([k, v]) => __formEncode(k) + "=" + __formEncode(v))
      .join("&");
  }
}

function __formEncode(s) {
  return encodeURIComponent(s).replace(/%20/g, "+");
}

function __formDecode(s) {
  return decodeURIComponent(String(s).replace(/\+/g, " "));
}

globalThis.URLSearchParams = URLSearchParamsShim;

// Entry-point bridge used by PluginHost::call_entry. `args` arrives as a
// real JS array (the Rust side embeds a JSON array literal, which is valid
// JS). Undefined results stringify to null so Rust always gets valid JSON.
globalThis.__baka_call_entry = async function (name, args) {
  const fn = module.exports[name];
  if (typeof fn !== "function") {
    throw new Error('entry "' + name + '" is not exported by this plugin');
  }
  const result = await fn.apply(module.exports, args);
  if (name === "getLyric" && result && typeof result === "object") {
    for (const key of ["rawLrc", "translation", "romanization"]) {
      if (typeof result[key] === "string") {
        result[key] = __baka.lyric_decode(result[key]);
      }
    }
    try {
      Object.assign(result, JSON.parse(__baka.lyric_parse(result.rawLrc || "", result.translation || null, result.romanization || null, args[0]?.artist || null)));
      result.parserBackend = "rust";
      result.decryptBackend = "rust";
    } catch (error) {
      result.parseError = String(error);
    }
  }
  return JSON.stringify(result === undefined ? null : result);
};

})();
"##;

pub const CJS_GLOBALS_JS: &str = r#"
globalThis.module = { exports: {} };
globalThis.exports = module.exports;
"#;

pub fn install_baka_namespace(ctx: &rquickjs::Ctx<'_>) -> rquickjs::Result<()> {
    let globals = ctx.globals();
    let baka = rquickjs::Object::new(ctx.clone())?;
    globals.set("__baka", baka)?;
    Ok(())
}
