/**
 * Golden-vector generator for the Rust crypto port.
 *
 * Loads the *reference* native modules (BakaMusic's compiled qmc2.node / ence.node)
 * and emits a JSON file of deterministic test vectors. The Rust baka-crypto crate
 * must reproduce every vector byte-for-byte.
 *
 * Usage: node scripts/gen-crypto-vectors.cjs > rust/crates/baka-crypto/tests/vectors.json
 */

const path = require("path");
const crypto = require("crypto");
const fs = require("fs");

const qmc2 = require(path.join(
  "D:/Github/Music/BakaMusic/native/qmc2/build/Release/qmc2.node",
));
const ence = require(path.join(
  "D:/Github/Music/BakaMusic/native/ence/build/Release/ence.node",
));

let counter = 0;
function rnd(n) {
  const out = Buffer.alloc(n);
  for (let i = 0; i < n; i += 32) {
    crypto.createHash("sha256").update(`baka-crypto-v2:${counter++}`).digest().copy(out, i);
  }
  return out;
}

// Test-only inverse of QQ-TEA. Every constructed key is checked by the native oracle.
function teaEncrypt(data, key) {
  const pad = (8 - (data.length + 10) % 8) % 8;
  const plain = Buffer.concat([Buffer.from([pad]), rnd(pad + 2), data, Buffer.alloc(7)]);
  const out = Buffer.alloc(plain.length);
  const words = Array.from({length: 4}, (_, i) => key.readUInt32BE(i * 4));
  let prevCipher = Buffer.alloc(8), prevMixed = Buffer.alloc(8);
  for (let off = 0; off < plain.length; off += 8) {
    const mixed = Buffer.from(plain.subarray(off, off + 8));
    for (let i = 0; i < 8; i++) mixed[i] ^= prevCipher[i];
    let y = mixed.readUInt32BE(0), z = mixed.readUInt32BE(4), sum = 0;
    const round = (v, a, b) => (((v << 4) + a) ^ (sum + v) ^ ((v >>> 5) + b)) >>> 0;
    for (let r = 0; r < 16; r++) {
      sum = (sum + 0x9e3779b9) >>> 0;
      y = (y + round(z, words[0], words[1])) >>> 0;
      z = (z + round(y, words[2], words[3])) >>> 0;
    }
    out.writeUInt32BE(y, off); out.writeUInt32BE(z, off + 4);
    for (let i = 0; i < 8; i++) out[off + i] ^= prevMixed[i];
    prevCipher = out.subarray(off, off + 8); prevMixed = mixed;
  }
  return out;
}

function wrapKey(key, v2 = false) {
  const teaKey = Buffer.alloc(16);
  for (let i = 0; i < 8; i++) {
    teaKey[i * 2] = Math.floor(Math.abs(Math.tan(106 + i * 0.1)) * 100) & 255;
    teaKey[i * 2 + 1] = key[i];
  }
  const v1 = Buffer.concat([key.subarray(0, 8), teaEncrypt(key.subarray(8), teaKey)]).toString("base64");
  if (!v2) return v1;
  const inner = teaEncrypt(Buffer.from(v1 + "\0\0", "latin1"), Buffer.from("2a2a232128232425265e6131635a2c54", "hex"));
  return "UVFNdXNpYyBFbmNWMixLZXk6" + teaEncrypt(inner, Buffer.from("3338365a4a592140232a24255e262928", "hex")).toString("base64");
}

function b64(buf) {
  return buf.toString("base64");
}

// ---- ekey vectors (V1-shaped and V2-prefixed; the function is deterministic so
// random inputs exercise the exact base64/tea/ekey port) ----
const ekeyInputs = [];
for (let i = 0; i < 40; i++) {
  ekeyInputs.push(b64(rnd(1 + i * 7 % 120)));
}
// A few V2-prefixed (prefix base64 of "QMusic EnC V2,Key:").
const v2prefix = Buffer.from("QMusic EnC V2,Key:", "utf8").toString("base64");
for (let i = 0; i < 10; i++) {
  ekeyInputs.push(v2prefix + b64(rnd(16 + i * 7 % 80)));
}
// Empty-ish edge cases.
ekeyInputs.push("", b64(rnd(5)), b64(rnd(11)));
for (const length of [9, 16, 128, 300, 320, 400]) {
  const key = rnd(length);
  for (const v2 of [false, true]) {
    const input = wrapKey(key, v2);
    if (!qmc2.decryptEKey(input)?.equals(key)) throw new Error("Native ekey fixture rejected");
    ekeyInputs.push(input);
    if (!v2) ekeyInputs.push(input.replace(/.{16}/g, "$& \r\n!"));
  }
}

const ekeyVectors = ekeyInputs.map((input) => {
  const out = qmc2.decryptEKey(input);
  return { input, out: out && out.length ? out.toString("hex") : null };
});

// ---- QMC2 stream decryption vectors ----
// MapL mode keys: len <= 300. RC4 mode keys: len > 300.
const qmc2Keys = [
  { name: "mapl-small", key: rnd(16) },
  { name: "mapl-medium", key: rnd(300) },
  { name: "rc4-320", key: rnd(320) },
  { name: "rc4-400", key: rnd(400) },
  { name: "mapl-1", key: rnd(1) },
  { name: "rc4-301", key: rnd(301) },
  { name: "rc4-zero-seeds", key: Buffer.alloc(320) },
];

const qmc2Vectors = [];
for (const { name, key } of qmc2Keys) {
  const handle = qmc2.createDecoder(Buffer.from(key));
  // Several (ciphertext-length, file-offset) shapes.
  const cases = [
    { len: 64, off: 0 },
    { len: 128, off: 0 },
    { len: 200, off: 60 },
    { len: 5120, off: 128 },
    { len: 4096, off: 1234 },
    { len: 8192, off: 100000 },
    { len: 300, off: 99999 },
    { len: 2048, off: 5120 },
    ...[127, 128, 5119, 5120, 32766, 32767, 32768].map(off => ({len: 1027, off})),
    {len: 0, off: 128},
  ];
  for (const { len, off } of cases) {
    const buf = rnd(len);
    const cipher = buf.toString("hex");
    qmc2.decrypt(handle, off, buf);
    qmc2Vectors.push({
      key: name,
      keyHex: key.toString("hex"),
      ekey: key.length > 8 ? wrapKey(key) : null,
      off,
      len,
      cipher,
      out: buf.toString("hex"),
    });
  }
  qmc2.destroyDecoder(handle);
}

// ---- CENC vectors: synthesize an encrypted MP4 and record header + decrypt ----
function u32(v) {
  const b = Buffer.alloc(4);
  b.writeUInt32BE(v >>> 0, 0);
  return b;
}
function u16(v) {
  const b = Buffer.alloc(2);
  b.writeUInt16BE(v >>> 0, 0);
  return b;
}
function box(type, payload) {
  return Buffer.concat([u32(payload.length + 8), Buffer.from(type, "latin1"), payload]);
}

// Build an enca sample entry (28-byte QTFF v0 base + sinf).
function encaSampleEntry(ivSize = 8, constantIv = Buffer.alloc(16, 0x37)) {
  const base = Buffer.alloc(28);
  base.writeUInt16BE(1, 6); // data_reference_index
  base.writeUInt16BE(2, 16); // channelcount
  base.writeUInt16BE(16, 18); // samplesize
  const sr = Buffer.alloc(4);
  sr.writeUInt32BE(44100, 0);
  sr.copy(base, 24);
  // frma -> 'alac'
  const frma = box("frma", Buffer.from("alac", "latin1"));
  // tenc: version0 flags0, reserved, isProtected=1, iv size 8, kid=0.., constant iv size 0
  const tenc = box(
    "tenc",
    Buffer.concat([
      Buffer.from([0, 0, 0, 0, 0, 0, 1, ivSize]),
      Buffer.alloc(16, 0x11), // KID
      ...(ivSize === 0 ? [Buffer.from([constantIv.length]), constantIv] : []),
    ]),
  );
  const schi = box("schi", tenc);
  const sinf = box("sinf", Buffer.concat([frma, schi]));
  return box("enca", Buffer.concat([base, sinf]));
}

function buildEncryptedMp4(seed, ivSize = 8, subsamples = false, co64 = false) {
  const n = 3 + (seed % 3); // sample count
  const sizes = [];
  for (let i = 0; i < n; i++) sizes.push(200 + ((seed + i) % 40) * 7);

  const stsd = box(
    "stsd",
    Buffer.concat([u32(0), u32(1), encaSampleEntry(ivSize)]),
  );
  const stsz = box(
    "stsz",
    Buffer.concat([u32(0), u32(0), u32(n), ...sizes.map(u32)]),
  );
  const stsc = box("stsc", Buffer.concat([u32(0), u32(1), u32(1), u32(n), u32(1)]));
  // single chunk at some file offset
  const mdatPayloadOffset = 4096;
  const chunkOffsets = [mdatPayloadOffset];
  const stco = box(co64 ? "co64" : "stco", Buffer.concat([u32(0), u32(1), ...(co64 ? [u32(0)] : []), u32(mdatPayloadOffset)]));
  // senc: per-sample IVs
  const sencPayload = Buffer.concat([
    u32(subsamples ? 2 : 0), // version+flags
    u32(n),
    ...Array.from({ length: n }, (_, i) => {
      const iv = Buffer.alloc(16, 0);
      const s = seed + i;
      for (let k = 0; k < ivSize; k++) iv[k] = (s * 7 + k) & 0xff;
      return Buffer.concat([iv.subarray(0, ivSize), ...(subsamples ? [u16(2), u16(7), u32(19), u16(5), u32(sizes[i] - 31)] : [])]);
    }),
  ]);
  const senc = box("senc", sencPayload);

  const stbl = box("stbl", Buffer.concat([stsd, stsz, stsc, stco, ...(ivSize ? [senc] : [])]));
  const minf = box("minf", Buffer.concat([stbl]));
  const mdia = box("mdia", minf);
  const trak = box("trak", mdia);
  const moov = box("moov", trak);
  const ftyp = box("ftyp", Buffer.from("M4A \u0000\u0000\u0000\u0000M4A mp42isom", "latin1"));

  // Place moov before mdat so header assembly is ftyp+moov+mdat.
  const mdatPayloadSize = sizes.reduce((a, b) => a + b, 0);
  const mdatBoxSize = mdatPayloadSize + 8;
  return { ftyp, moov, mdatPayloadOffset, mdatPayloadSize, mdatBoxSize, sizes, n, ivSize, seed };
}

const cencVectors = [];
for (const [seed, ivSize, subsamples, co64] of [[0,8,false,false], [1,8,false,false], [2,8,false,false], [7,8,false,false], [3,16,true,true], [4,8,true,false], [5,0,false,true]]) {
  const mp4 = buildEncryptedMp4(seed, ivSize, subsamples, co64);
  const cek = Buffer.alloc(16, seed + 3);
  const handle = ence.createDecoder(
    mp4.ftyp,
    mp4.moov,
    cek,
    mp4.mdatPayloadOffset,
    mp4.mdatPayloadSize,
  );
  const info = ence.getInfo(handle);
  const header = ence.getHeader(handle);
  // Decrypt a couple of mdat-relative regions.
  const decryptRegions = [];
  const plainLen = mp4.sizes[0];
  const region = rnd(plainLen + 40);
  const cipher0 = region.subarray(0, plainLen).toString("hex");
  ence.decrypt(handle, 0, region.subarray(0, plainLen));
  decryptRegions.push({ rel: 0, len: plainLen, cipher: cipher0, out: region.subarray(0, plainLen).toString("hex") });
  if (mp4.n >= 2) {
    const r2 = rnd(mp4.sizes[1]);
    const cipher1 = r2.toString("hex");
    ence.decrypt(handle, mp4.sizes[0], r2);
    decryptRegions.push({ rel: mp4.sizes[0], len: mp4.sizes[1], cipher: cipher1, out: r2.toString("hex") });
  }
  for (const [rel, len] of [[0, mp4.mdatPayloadSize], [3, 61], [mp4.sizes[0] - 11, 77], [mp4.mdatPayloadSize - 19, 19]]) {
    const buffer = rnd(len), cipher = buffer.toString("hex");
    ence.decrypt(handle, rel, buffer);
    decryptRegions.push({rel, len, cipher, out: buffer.toString("hex")});
  }
  cencVectors.push({
    seed,
    cek: cek.toString("hex"),
    ftyp: mp4.ftyp.toString("hex"),
    moov: mp4.moov.toString("hex"),
    mdatPayloadOffset: mp4.mdatPayloadOffset,
    mdatPayloadSize: mp4.mdatPayloadSize,
    info,
    header: header.toString("hex"),
    decryptRegions,
  });
  ence.destroyDecoder(handle);
}

const vectors = {
  generator: "baka-crypto-v2",
  ekey: ekeyVectors,
  qmc2: qmc2Vectors,
  cenc: cencVectors,
};

const output = JSON.stringify(vectors, null, 2) + "\n";
if (process.argv[2]) fs.writeFileSync(process.argv[2], output);
else process.stdout.write(output);
