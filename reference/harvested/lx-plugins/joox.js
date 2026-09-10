"use strict";
Object.defineProperty(exports, "__esModule", { value: true });

const axios_1 = require("axios");
const CryptoJs = require("crypto-js");

const axios = axios_1.default || axios_1;
let pakoInstance;

const PAGE_SIZE = 20;
const DETAIL_PAGE_SIZE = 50;
const OPEN_API_BASE = "https://cache.api.joox.com";
const SEARCH_URL = "http://avatar.api.joox.com/commonCgi/search/get";
const MUSIC_EXPRESS_URL = "http://hk.app.joox.com/fcgi-bin/music_express";
const TRACK_SECRET_KEY = "Jo0x@t3Nc3nT";
const SONG_ID_AES_KEY = CryptoJs.enc.Utf8.parse(
  CryptoJs.enc.Base64.parse("aWJnSUJHMTIzNDUhQCMkJQ==").toString(CryptoJs.enc.Utf8)
);

const DEFAULT_HEADERS = {
  "User-Agent":
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36",
  Referer: "https://www.joox.com/",
  Origin: "https://www.joox.com",
};

const AUDIO_HEADERS = {
  "User-Agent": "JOOX 70003(android 10)",
  Referer: "https://www.joox.com/",
};

const QUALITY_MAP = {
  "128k": {
    header: "M500",
    ext: ".mp3",
    keys: ["128", "k128Map", "size128", "n128Size", "size_128"],
    bitrate: 128000,
  },
  "192k": {
    header: "C600",
    ext: ".m4a",
    keys: ["192", "k192Map", "size192", "n192Size"],
    bitrate: 192000,
  },
  "320k": {
    header: "M800",
    ext: ".mp3",
    keys: ["320", "k320Map", "size320", "n320Size", "320size", "size_320"],
    bitrate: 320000,
  },
  flac: {
    header: "F000",
    ext: ".flac",
    keys: ["flac", "kflacMap", "sizeflac", "nflacSize", "sizeFlac"],
    bitrate: 1411000,
  },
  hires: {
    header: "RS01",
    ext: ".flac",
    keys: ["hires", "kHiResMap", "sizehires", "nhiresSize"],
    bitrate: 2304000,
  },
  atmos: {
    header: "Q0M0",
    ext: ".flac",
    keys: ["stereo_atmos", "kStereoAtmosMap", "atmos"],
    bitrate: 1411000,
  },
  master: {
    header: "AIM0",
    ext: ".flac",
    keys: ["master_tape", "kMasterTapeMap", "master"],
    bitrate: 5500000,
  },
};

const SEARCH_TYPES = {
  music: 0,
  album: 1,
  artist: 2,
  sheet: 3,
};

const LYRIC_CONTENT_KEYS = ["qrc_content", "lrc_content", "transLrc_content"];
const LYRIC_TEXT_KEYS = ["rawLrc", "lyric", "lyrics", "lrc"];

function getUserOptions() {
  const variables =
    typeof env !== "undefined" && env && typeof env.getUserVariables === "function"
      ? env.getUserVariables() || {}
      : {};
  return {
    country: variables.country || variables.COUNTRY || "hk",
    lang: variables.lang || variables.LANG || "zh_CN",
  };
}

function encodeSongId(songId) {
  if (!/^\d+$/.test(String(songId))) return songId;
  return CryptoJs.AES.encrypt(String(songId), SONG_ID_AES_KEY, {
    mode: CryptoJs.mode.ECB,
    padding: CryptoJs.pad.Pkcs7,
  })
    .toString()
    .replace(/\//g, "_");
}

function safeDecodeText(value) {
  if (value == null) return "";
  if (typeof value !== "string") return String(value);

  const text = value
    .replace(/&quot;/g, '"')
    .replace(/&#39;/g, "'")
    .replace(/&amp;/g, "&")
    .replace(/&lt;/g, "<")
    .replace(/&gt;/g, ">");

  if (/^\d{4}-\d{2}-\d{2}(?:\s|$)/.test(text)) return text;
  if (!/^[A-Za-z0-9+/_-]+={0,2}$/.test(text) || text.length < 8) return text;

  try {
    const normalized = text.replace(/-/g, "+").replace(/_/g, "/");
    const padded = normalized + "=".repeat((4 - (normalized.length % 4)) % 4);
    const decoded = CryptoJs.enc.Base64.parse(padded).toString(CryptoJs.enc.Utf8);
    if (!decoded || decoded.includes("\uFFFD") || /[\u0000-\u001F]/.test(decoded)) return text;
    return decoded;
  } catch (error) {
    return text;
  }
}

function decodeBase64Content(value) {
  if (value == null) return "";
  const text = String(value).trim();
  if (!text) return "";

  try {
    const normalized = text.replace(/\s+/g, "").replace(/-/g, "+").replace(/_/g, "/");
    const padded = normalized + "=".repeat((4 - (normalized.length % 4)) % 4);
    const decoded = CryptoJs.enc.Base64.parse(padded).toString(CryptoJs.enc.Utf8);
    return decoded && !decoded.includes("\uFFFD") ? decoded : text;
  } catch (error) {
    return text;
  }
}

function directLyricText(payload) {
  if (!payload || typeof payload !== "object") return "";

  for (const key of LYRIC_CONTENT_KEYS) {
    if (typeof payload[key] === "string" && payload[key].trim()) {
      return decodeBase64Content(payload[key]);
    }
  }

  for (const key of LYRIC_TEXT_KEYS) {
    if (typeof payload[key] === "string" && payload[key].trim()) return payload[key];
  }

  return "";
}

function trimCdata(text) {
  return String(text || "")
    .replace(/^\s*<!\[CDATA\[/, "")
    .replace(/\]\]>\s*$/, "")
    .replace(/<[^>]+>/g, "")
    .replace(/&quot;/g, '"')
    .replace(/&#39;/g, "'")
    .replace(/&apos;/g, "'")
    .replace(/&amp;/g, "&")
    .replace(/&lt;/g, "<")
    .replace(/&gt;/g, ">")
    .trim();
}

function escapeRegExp(text) {
  return String(text).replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

function escapeXML(text) {
  return String(text || "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&apos;");
}

function unwrapJsonPayload(payload) {
  if (!payload) return {};
  if (typeof payload === "object") return payload;

  const text = String(payload).trim();
  const callbackMatch = text.match(/^[\w$.]+\(([\s\S]*)\)\s*;?$/);
  const jsonText = callbackMatch ? callbackMatch[1] : text;
  try {
    return JSON.parse(jsonText);
  } catch (error) {
    return {};
  }
}

function normalizeTrackId(trackId) {
  return String(trackId || "").trim().replace(/\//g, "_");
}

function normalizeEntityId(id) {
  return String(id || "").trim();
}

function toQuery(pairs) {
  return pairs.map(([key, value]) => `${key}=${encodeURIComponent(value)}`).join("&");
}

function buildTrackUrl(trackId) {
  const options = getUserOptions();
  const id = normalizeTrackId(trackId);
  // Sign only country/lang/lyric/id — including fs/im makes secret invalid (-10005).
  const signPairs = [
    ["country", options.country],
    ["lang", options.lang],
    ["lyric", "1"],
    ["id", id],
  ];
  const signQuery = toQuery(signPairs);
  const secret = CryptoJs.MD5(TRACK_SECRET_KEY + signQuery).toString();
  const requestPairs = signPairs.filter(([key]) => key !== "id");
  requestPairs.push(["secret", secret]);
  // Keep +/= in path (do not encodeURIComponent the whole id)
  return `${OPEN_API_BASE}/openjoox2/v1/track/${id}?${toQuery(requestPairs)}`;
}

function qualityValueUsable(value) {
  if (value == null || value === false) return false;
  if (typeof value === "number") return value > 0;
  if (typeof value === "string") return value !== "" && value !== "0" && value !== "false";
  if (typeof value === "object") {
    if ("size" in value) return Number(value.size) > 0;
    if ("file_size" in value) return Number(value.file_size) > 0;
    if ("filesize" in value) return Number(value.filesize) > 0;
    return Object.keys(value).length > 0;
  }
  return true;
}

function qualitySize(value) {
  if (value == null || value === false || value === "") return undefined;
  if (typeof value === "number") {
    return Number.isFinite(value) && value > 0 ? value : undefined;
  }
  if (typeof value === "string") {
    const n = Number(value);
    return Number.isFinite(n) && n > 0 ? n : undefined;
  }
  if (typeof value === "object") {
    return (
      qualitySize(value.size) ||
      qualitySize(value.file_size) ||
      qualitySize(value.filesize) ||
      qualitySize(value.fileSize) ||
      undefined
    );
  }
  return undefined;
}

function parseKbpsMap(kbpsMap) {
  if (!kbpsMap) return {};
  if (typeof kbpsMap === "object") return kbpsMap;
  try {
    return JSON.parse(kbpsMap);
  } catch (error) {
    return {};
  }
}

/** Prefer primary size; keep fallback size when primary is empty. */
function mergeQualities(primary, fallback) {
  const result = {};
  const keys = new Set([
    ...Object.keys(fallback && typeof fallback === "object" ? fallback : {}),
    ...Object.keys(primary && typeof primary === "object" ? primary : {}),
  ]);
  keys.forEach((key) => {
    const p = (primary && primary[key]) || {};
    const f = (fallback && fallback[key]) || {};
    const size = qualitySize(p.size) || qualitySize(f.size);
    const bitrate = p.bitrate || f.bitrate || (QUALITY_MAP[key] && QUALITY_MAP[key].bitrate);
    if (size != null || bitrate != null || Object.keys(p).length || Object.keys(f).length) {
      result[key] = {
        ...f,
        ...p,
        ...(bitrate != null ? { bitrate } : {}),
        ...(size != null ? { size } : {}),
      };
    }
  });
  return result;
}

function hasQualitySizes(qualities) {
  if (!qualities || typeof qualities !== "object") return false;
  return Object.keys(qualities).some((key) => qualitySize(qualities[key] && qualities[key].size) != null);
}

function hasAnyQualities(qualities) {
  return !!(qualities && typeof qualities === "object" && Object.keys(qualities).length > 0);
}

function parseQualities(raw, fallbackQualities) {
  raw = raw || {};
  const map = parseKbpsMap(raw.kbps_map || raw.kbpsMap || raw.file_kbps_map);
  const qualities = {};

  Object.keys(QUALITY_MAP).forEach((quality) => {
    const info = QUALITY_MAP[quality];
    const matchedKey = info.keys.find((key) => qualityValueUsable(map[key] || raw[key]));
    if (matchedKey) {
      const size = qualitySize(map[matchedKey] || raw[matchedKey]);
      qualities[quality] = {
        bitrate: info.bitrate,
        ...(size != null ? { size } : {}),
      };
    }
  });

  // Common flat size fields from commonCgi search / web_get_songinfo
  const sizeFieldPairs = [
    ["128k", ["size128", "n128Size", "size_128", "file_size_128"]],
    ["192k", ["size192", "n192Size", "size_192"]],
    ["320k", ["size320", "n320Size", "320size", "size_320", "file_size_320"]],
    ["flac", ["sizeflac", "nflacSize", "sizeFlac", "size_flac", "file_size_flac", "size"]],
    ["hires", ["sizehires", "nhiresSize", "size_hires"]],
  ];
  sizeFieldPairs.forEach(([quality, fields]) => {
    for (const field of fields) {
      // raw.size is often the flac/package size; only use for flac key
      if (field === "size" && quality !== "flac") continue;
      if (qualityValueUsable(raw[field])) {
        const size = qualitySize(raw[field]);
        qualities[quality] = {
          ...(qualities[quality] || {}),
          bitrate:
            (qualities[quality] && qualities[quality].bitrate) ||
            QUALITY_MAP[quality].bitrate,
          ...(size != null ? { size } : {}),
        };
        break;
      }
    }
  });

  // OpenJOOX track/album payloads often only have has_hq / has_hifi (no size)
  const hasHq = Number(raw.has_hq) > 0;
  const hasHifi = Number(raw.has_hifi) > 0;
  const playable = raw.is_playable === true || Number(raw.is_playable) > 0;

  if (hasHq || hasHifi || playable || Object.keys(map).length > 0) {
    if (!qualities["128k"] && (hasHq || hasHifi || playable || qualityValueUsable(map["128"]))) {
      qualities["128k"] = {
        bitrate: 128000,
        ...(qualitySize(map["128"]) != null ? { size: qualitySize(map["128"]) } : {}),
      };
    }
  }
  if (hasHq || qualityValueUsable(map["192"]) || qualityValueUsable(map["320"])) {
    if (!qualities["192k"] && (hasHq || qualityValueUsable(map["192"]))) {
      qualities["192k"] = {
        bitrate: 192000,
        ...(qualitySize(map["192"]) != null ? { size: qualitySize(map["192"]) } : {}),
      };
    }
    if (!qualities["320k"] && (hasHq || qualityValueUsable(map["320"]))) {
      qualities["320k"] = {
        bitrate: 320000,
        ...(qualitySize(map["320"]) != null ? { size: qualitySize(map["320"]) } : {}),
      };
    }
  }
  if ((hasHifi || qualityValueUsable(map.flac)) && !qualities["flac"]) {
    qualities["flac"] = {
      bitrate: 1411000,
      ...(qualitySize(map.flac) != null ? { size: qualitySize(map.flac) } : {}),
    };
  }
  if (qualityValueUsable(map.hires) && !qualities.hires) {
    qualities.hires = { bitrate: 2304000, size: qualitySize(map.hires) };
  }
  if (qualityValueUsable(map.stereo_atmos) && !qualities.atmos) {
    qualities.atmos = { bitrate: 1411000, size: qualitySize(map.stereo_atmos) };
  }
  if (qualityValueUsable(map.master_tape) && !qualities.master) {
    qualities.master = { bitrate: 5500000, size: qualitySize(map.master_tape) };
  }

  // Merge with previous item: keep real sizes only, never invent/estimate.
  return mergeQualities(qualities, fallbackQualities || raw.qualities);
}

/** JOOX multi-artist separators: "A & B", "A/B", "A、B", "A feat. B", etc. */
const JOOX_ARTIST_SPLIT = /\s*(?:&|＆|\+|·|•|feat\.?|ft\.?|x|X|,|，|、|\/|／)\s*/;

function splitJooxArtistNames(text) {
  return safeDecodeText(text || "")
    .split(JOOX_ARTIST_SPLIT)
    .map((name) => name.trim())
    .filter(Boolean);
}

function splitJooxArtistIds(text) {
  if (text == null || text === "") return [];
  return String(text)
    .split(JOOX_ARTIST_SPLIT)
    .map((id) => id.trim())
    .filter(Boolean);
}

function buildSingerList(raw) {
  raw = raw || {};
  // commonCgi search: singerInfo[{singerid,singername}]; openjoox: artist_list[{id,name}]
  const list =
    raw.singerInfo ||
    raw.singer_info ||
    raw.artist_list ||
    raw.singer_list ||
    raw.singers ||
    raw.artists ||
    raw.artistList ||
    raw.singerList ||
    [];

  if (Array.isArray(list) && list.length) {
    const result = [];
    list.forEach((artist) => {
      if (artist == null) return;
      if (typeof artist === "string" || typeof artist === "number") {
        splitJooxArtistNames(String(artist)).forEach((name) => {
          result.push({ id: undefined, name, avatar: "" });
        });
        return;
      }
      const nameRaw = safeDecodeText(
        artist.name ||
          artist.singername ||
          artist.singer_name ||
          artist.artist_name ||
          artist.title ||
          ""
      );
      const id =
        artist.id ||
        artist.singerid ||
        artist.singer_id ||
        artist.artist_id ||
        artist.singerId;
      const avatar =
        artist.imageUrl ||
        artist.avatar ||
        artist.url ||
        artist.pic ||
        artist.cover_url ||
        artist.singer_url ||
        "";
      // Prefer one entry per API artist object (each already has its own id).
      // Only re-split when a single object packs joined names without a list of peers.
      if (list.length === 1) {
        const names = splitJooxArtistNames(nameRaw);
        if (names.length > 1) {
          const ids = splitJooxArtistIds(id);
          names.forEach((name, index) => {
            result.push({
              id: ids[index] || (index === 0 ? id : undefined),
              name,
              avatar: index === 0 ? avatar || "" : "",
            });
          });
          return;
        }
      }
      if (nameRaw || id) {
        result.push({
          id: id != null && id !== "" ? String(id) : undefined,
          name: nameRaw || "",
          avatar: avatar || "",
        });
      }
    });
    if (result.length) {
      return result;
    }
  }

  // Fallback: joined string fields (msinger / artist) + optional multi ids
  const names = splitJooxArtistNames(
    raw.msinger || raw.singername || raw.artist || ""
  );
  const ids = splitJooxArtistIds(
    raw.msingerid || raw.singerid || raw.artist_id || raw.artistid
  );
  return names.map((name, index) => ({
    id: ids[index] || (index === 0 ? raw.msingerid || raw.singerid : undefined),
    name,
    avatar: index === 0 ? raw.singer_url || raw.singerUrl || "" : "",
  }));
}

/** Prefer the richer multi-artist list when track enrich would collapse to one. */
function pickSingerList(primary, fallback) {
  const a = Array.isArray(primary) ? primary : [];
  const b = Array.isArray(fallback) ? fallback : [];
  if (a.length > 1) return a;
  if (b.length > 1) return b;
  return a.length ? a : b;
}

function firstImage(raw) {
  if (!raw || typeof raw !== "object") return "";
  // Already-normalized host fields must be kept (enrich re-format used to wipe them).
  if (typeof raw.artwork === "string" && raw.artwork) return raw.artwork;
  if (typeof raw.coverImg === "string" && raw.coverImg) return raw.coverImg;
  if (typeof raw.avatar === "string" && raw.avatar) return raw.avatar;
  if (raw.imgSrc) return raw.imgSrc;
  if (raw.album_url) return raw.album_url;
  if (raw.malbum_url) return raw.malbum_url;
  if (raw.imageUrl) return raw.imageUrl;
  if (raw.cover) return raw.cover;
  if (raw.picUrl) return raw.picUrl;
  if (raw.pic) return typeof raw.pic === "string" ? raw.pic : "";
  if (Array.isArray(raw.images) && raw.images.length) {
    const preferred =
      raw.images.find((image) => Number(image.width || image.height) >= 300) ||
      raw.images[0];
    if (!preferred) return "";
    if (typeof preferred === "string") return preferred;
    return preferred.url || preferred.src || "";
  }
  // Nested album / artist covers
  if (raw.album && typeof raw.album === "object") {
    const nested = firstImage(raw.album);
    if (nested) return nested;
  }
  if (raw.artistInfo && typeof raw.artistInfo === "object") {
    const nested = firstImage(raw.artistInfo);
    if (nested) return nested;
  }
  return "";
}

function resolveMediaMid(raw) {
  raw = raw || {};
  return raw.songmid || "";
}

/**
 * Pick full-song duration in seconds.
 * Free/preview APIs sometimes expose 30s trial length — never let that
 * overwrite a longer known duration when merging.
 */
function pickDurationSeconds(raw, fallback) {
  raw = raw || {};
  fallback = fallback || {};
  // Prefer full-length fields first; minterval is valid from web_get_songinfo
  // but free/trial payloads may carry 30 here or as free_duration.
  const candidates = [
    raw.play_duration,
    raw.playtime,
    raw.play_time,
    raw.duration,
    raw.song_duration,
    raw.songtime,
    raw.interval,
    raw.minterval,
    raw.time,
    fallback.duration,
  ];
  // Explicit free/trial lengths — only used if nothing better exists.
  const trialCandidates = [
    raw.free_duration,
    raw.free_play_duration,
    raw.trial_duration,
    raw.try_duration,
    raw.preview_duration,
  ];

  let best = 0;
  for (const value of candidates) {
    let n = Number(value);
    if (!Number.isFinite(n) || n <= 0) continue;
    // ms → s (full songs are rarely > 10000 seconds)
    if (n > 10000) n = Math.floor(n / 1000);
    else n = Math.floor(n);
    if (n > best) best = n;
  }

  if (best > 0) {
    return best;
  }

  for (const value of trialCandidates) {
    let n = Number(value);
    if (!Number.isFinite(n) || n <= 0) continue;
    if (n > 10000) n = Math.floor(n / 1000);
    else n = Math.floor(n);
    if (n > best) best = n;
  }
  return best > 0 ? best : undefined;
}

function formatMusicItem(raw, fallback) {
  raw = raw || {};
  fallback = fallback || {};

  const id = normalizeTrackId(
    raw.encodeSongId ||
      raw.songid ||
      raw.id ||
      fallback.encodeSongId ||
      fallback.songid ||
      fallback.id
  );
  const singerList = pickSingerList(buildSingerList(raw), fallback.singerList);
  const title = safeDecodeText(raw.msong || raw.name || raw.songname || raw.title || fallback.title || "");
  const album = safeDecodeText(raw.malbum || raw.album_name || raw.albumName || raw.albumname || raw.album || fallback.album || "");
  const duration = pickDurationSeconds(raw, fallback);

  // Merge track payload with previous item qualities so album enrich does not drop real sizes.
  const qualities = parseQualities(raw, fallback.qualities || raw.qualities);
  const rawMvId = raw.vid || raw.mv_id || raw.mvid;
  const fallbackMvId = fallback.mvId || fallback.vid || fallback.mv;
  const mvId = (rawMvId && String(rawMvId) !== "0" ? rawMvId : undefined)
    || (fallbackMvId && String(fallbackMvId) !== "0" ? fallbackMvId : undefined);
  const mvFlag = raw.mv_flag ?? raw.mvFlag ?? fallback.mv_flag ?? fallback.mvFlag;

  return {
    ...fallback,
    id,
    encodeSongId: id,
    songmid: raw.songmid || fallback.songmid,
    songInfoMid: raw.songInfoMid || raw.mmid || fallback.songInfoMid,
    mmid: raw.mmid || fallback.mmid,
    mediaMid: resolveMediaMid(raw) || fallback.mediaMid,
    title,
    artist:
      singerList.map((artist) => artist.name).filter(Boolean).join(", ") ||
      safeDecodeText(raw.msinger || raw.singername || raw.artist || fallback.artist || ""),
    singerList,
    album,
    albumId: raw.malbumid || raw.album_id || raw.albumid || fallback.albumId,
    artwork: firstImage(raw) || firstImage(fallback) || fallback.artwork || "",
    duration,
    qualities: Object.keys(qualities).length ? qualities : fallback.qualities || {},
    fee: raw.vip_flag || raw.flag ? Number(raw.vip_flag || raw.flag) : fallback.fee || 0,
    rawLrc: directLyricText(raw) || fallback.rawLrc,
    mv: mvId || undefined,
    mvId: mvId || undefined,
    vid: mvId || undefined,
    mvFlag: mvFlag != null ? Number(mvFlag) : undefined,
    mv_flag: mvFlag != null ? Number(mvFlag) : undefined,
    platform: "JOOX",
  };
}

function formatAlbumItem(raw) {
  raw = raw || {};
  const singerList = buildSingerList(raw);
  return {
    id: normalizeEntityId(raw.id || raw.album_id || raw.albumid),
    title: safeDecodeText(raw.name || raw.album_name || raw.albumName || raw.title || ""),
    artist: singerList.map((artist) => artist.name).join(", "),
    singerList,
    artwork: firstImage(raw),
    date: raw.publish_date || raw.release_date || raw.publicTime || "",
    description: safeDecodeText(raw.description || raw.desc || ""),
    musicCount: raw.track_count || raw.song_count || raw.total_count,
    platform: "JOOX",
  };
}

function formatArtistItem(raw) {
  raw = raw || {};
  // artistDetail wraps payload in artistInfo
  const info = raw.artistInfo && typeof raw.artistInfo === "object" ? raw.artistInfo : raw;
  return {
    id: normalizeEntityId(info.id || raw.id || raw.artist_id || raw.singerid),
    name: safeDecodeText(
      info.name || raw.name || raw.artist_name || raw.singer_name || raw.title || ""
    ),
    avatar: firstImage(info) || firstImage(raw) || "",
    description: safeDecodeText(
      info.description || raw.description || raw.desc || ""
    ),
    worksNum:
      info.song_num ||
      raw.song_num ||
      raw.track_count ||
      raw.song_count ||
      raw.total_count,
    albumNum: info.album_num || raw.album_num,
    fans: info.follower_num || raw.follower_num,
    platform: "JOOX",
  };
}

function formatSheetItem(raw) {
  raw = raw || {};
  return {
    id: normalizeEntityId(raw.id || raw.playlist_id || raw.dissid),
    title: safeDecodeText(raw.name || raw.title || raw.dissname || ""),
    artist: safeDecodeText(
      raw.artist ||
        raw.creator_name ||
        (raw.creator && (raw.creator.name || raw.creator.nickname)) ||
        ""
    ),
    artwork: firstImage(raw),
    description: safeDecodeText(raw.description || raw.desc || raw.introduction || ""),
    date: raw.publish_date || raw.update_time || raw.createTime || "",
    musicCount: raw.track_count || raw.track_num || raw.song_count,
    playCount: raw.play_count || raw.listen_count || raw.listennum,
    platform: "JOOX",
  };
}

function formatTopListItem(raw) {
  raw = raw || {};
  return {
    id: raw.id,
    title: safeDecodeText(raw.name || raw.title || ""),
    description: safeDecodeText(raw.description || raw.desc || raw.update_time || ""),
    coverImg: firstImage(raw),
    artwork: firstImage(raw),
    period: raw.period || raw.update_time || "",
    updateTime: raw.update_time,
    platform: "JOOX",
  };
}

function normalizeTrackList(list) {
  const result = [];
  if (!Array.isArray(list)) return result;

  list.forEach((item) => {
    if (Array.isArray(item)) {
      item.forEach((child) => {
        if (child && typeof child === "object") result.push(child);
      });
      return;
    }

    if (item && typeof item === "object") {
      if (item.track && typeof item.track === "object") {
        result.push(item.track);
        return;
      }
      if (item.song && typeof item.song === "object") {
        result.push(item.song);
        return;
      }
      result.push(item);
    }
  });

  return result;
}

function unwrapTrackArray(candidate) {
  if (Array.isArray(candidate)) return candidate;
  if (candidate && typeof candidate === "object") {
    if (Array.isArray(candidate.items)) return candidate.items;
    if (Array.isArray(candidate.list)) return candidate.list;
    if (Array.isArray(candidate.tracks)) return candidate.tracks;
    if (Array.isArray(candidate.songlist)) return candidate.songlist;
  }
  return null;
}

function extractTrackList(payload) {
  if (!payload) return [];
  if (Array.isArray(payload)) return normalizeTrackList(payload);

  // albumTracks.tracks is often { items: [...] } not a plain array
  const unwrapped = unwrapTrackArray(payload);
  if (unwrapped) return normalizeTrackList(unwrapped);

  const data = payload.data || payload.result || payload;
  const candidates = [
    data.songlist,
    data.song_list,
    data.songs,
    data.tracks,
    data.item_list,
    data.items,
    data.list,
    data.body,
    payload.songlist,
    payload.song_list,
    payload.item_list,
    payload.items,
    payload.tracks,
  ];

  for (const candidate of candidates) {
    const list = unwrapTrackArray(candidate);
    if (list) return normalizeTrackList(list);
  }

  if (Array.isArray(data.section_list)) {
    const section =
      data.section_list.find((item) => item.section_type === 0) ||
      data.section_list.find((item) => /song/i.test(String(item.section_title || item.title || "")));
    if (section && Array.isArray(section.item_list)) return normalizeTrackList(section.item_list);
  }

  return [];
}

function extractList(payload, keys) {
  if (!payload) return [];
  if (Array.isArray(payload)) return payload;

  const data = payload.data || payload.result || payload;
  for (const key of keys) {
    const value = key.split(".").reduce((current, part) => (current ? current[part] : undefined), data);
    if (Array.isArray(value)) return value;
  }
  return [];
}

function pageParams(extra) {
  const options = getUserOptions();
  return {
    country: options.country,
    lang: options.lang,
    ...extra,
  };
}

async function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

async function requestPage(path, params) {
  let lastError = null;
  for (let attempt = 0; attempt < 2; attempt++) {
    try {
      const response = await axios.get(`${OPEN_API_BASE}/page/${path}`, {
        params: pageParams(params),
        headers: DEFAULT_HEADERS,
        timeout: 15000,
      });
      return response.data || {};
    } catch (error) {
      lastError = error;
      if (attempt === 0) {
        await sleep(250);
      }
    }
  }
  throw lastError || new Error(`JOOX page ${path} failed`);
}

async function searchByType(query, page, type, formatter, keys) {
  if (page > 1) return { isEnd: true, data: [] };

  const response = await axios.get(`${OPEN_API_BASE}/openjoox/v2/search_type`, {
    params: pageParams({
      key: query,
      type,
    }),
    headers: DEFAULT_HEADERS,
    timeout: 10000,
  });

  const list = extractList(response.data, keys);
  return {
    isEnd: response.data ? response.data.has_more !== true : true,
    data: list.slice(0, PAGE_SIZE).map(formatter),
  };
}

function hasMusicInfoPayload(info) {
  if (!info || typeof info !== "object") return false;
  return Boolean(
    info.encodeSongId ||
      info.songid ||
      info.id ||
      info.songmid ||
      info.songInfoMid ||
      info.mmid ||
      info.kbps_map ||
      info.kbpsMap ||
      info.size128 ||
      info.size320 ||
      info.msong ||
      info.name ||
      info.has_hq ||
      info.has_hifi
  );
}

async function getTrackInfo(songId) {
  const response = await axios.get(buildTrackUrl(songId), {
    headers: DEFAULT_HEADERS,
    timeout: 10000,
  });
  return response.data || {};
}

/** web_get_songinfo: reliable songmid + minterval (full duration), even when openjoox2 track 401s. */
async function getWebSongInfo(songId) {
  if (!songId) return null;
  try {
    const response = await axios.get("http://api.joox.com/web-fcgi-bin/web_get_songinfo", {
      params: {
        songid: String(songId),
        country: getUserOptions().country,
        lang: getUserOptions().lang,
      },
      headers: DEFAULT_HEADERS,
      timeout: 10000,
      // JSONP: MusicInfoCallback({...})
      transformResponse: [
        (data) => {
          if (typeof data !== "string") return data;
          const text = data.trim();
          const match = text.match(/^[\w$.]*\(([\s\S]*)\)\s*;?\s*$/);
          if (match) {
            try {
              return JSON.parse(match[1]);
            } catch (e) {
              return {};
            }
          }
          try {
            return JSON.parse(text);
          } catch (e) {
            return {};
          }
        },
      ],
    });
    return response.data && typeof response.data === "object" ? response.data : null;
  } catch (e) {
    return null;
  }
}

/**
 * Heavy per-track enrich (songmid / quality sizes). Only for play/download paths.
 * Do NOT use on full artist/album lists — 60+ tracks × multi-request times out.
 */
async function enrichMusicItems(items, options) {
  const list = Array.isArray(items) ? items : [];
  if (!list.length) return [];
  // light: return as-is (already formatMusicItem'd)
  if (options && options.light) {
    return list;
  }

  const result = new Array(list.length);
  let cursor = 0;
  const workerCount = Math.min(4, list.length);
  // Hard budget so list UIs never hang forever if someone calls full mode on large lists
  const overallMs = (options && options.timeoutMs) || 20000;
  const deadline = Date.now() + overallMs;

  async function worker() {
    while (cursor < list.length) {
      if (Date.now() > deadline) {
        // Fill remaining with originals
        while (cursor < list.length) {
          const index = cursor++;
          if (result[index] == null) result[index] = list[index];
        }
        return;
      }
      const index = cursor++;
      try {
        result[index] = (await getMusicInfo(list[index])) || list[index];
      } catch (error) {
        result[index] = list[index];
      }
    }
  }

  await Promise.all(Array.from({ length: workerCount }, worker));
  for (let i = 0; i < list.length; i++) {
    if (result[i] == null) result[i] = list[i];
  }
  return result;
}

function buildSearchBody(query, type, sin, ein) {
  const options = getUserOptions();
  return {
    header: {
      iUid: "0",
      iSid: "0",
      iCv: 671154790,
      sPhoneType: "Android-M2012K11AC",
      sOpenUdid: "fffffffffda6788700000192e18d016e",
      iMcc: "65535",
      iMnc: "65535",
      sCountry: "CN",
      sLang: options.lang,
      iWmid: "334619483",
      iChid: "000",
      sBackendCountry: options.country,
      iUserType: 2,
      sOsVer: "33",
      sSkey: "",
      iNetType: 1,
      iMlid: "0",
      iVip: 0,
      iVvip: 0,
      iAppStoreChannel: 0,
      iTerminalType: 1,
      sAppid: "1000716",
      sDebugInfo: "",
    },
    type,
    keyword: query,
    keyword_source: 0,
    search_id: "27312821361563828",
    sin,
    ein,
    search_channel: "",
    nqc_flag: 0,
    custom_params: { ambi_data: "" },
  };
}

function extractCommonCgiSongs(payload) {
  const result = [];
  const groups =
    payload && Array.isArray(payload.song_aggregation_list) ? payload.song_aggregation_list : [];
  groups.forEach((group) => {
    const items = group && Array.isArray(group.item_list) ? group.item_list : [];
    items.forEach((item) => {
      const song = item && item.song_info ? item.song_info : item;
      if (song && typeof song === "object" && (song.songmid || song.songid)) {
        result.push(song);
      }
    });
  });

  if (!result.length && payload && Array.isArray(payload.ktrack_item_list)) {
    payload.ktrack_item_list.forEach((item) => {
      const song = item && item.song_info ? item.song_info : item;
      if (song && typeof song === "object") result.push(song);
    });
  }

  return result;
}

async function searchMusic(query, page) {
  const currentPage = page || 1;
  const sin = (currentPage - 1) * PAGE_SIZE;
  const ein = sin + PAGE_SIZE - 1;

  const response = await axios.post(
    SEARCH_URL,
    buildSearchBody(query, SEARCH_TYPES.music, sin, ein),
    {
      headers: { "Content-Type": "application/json" },
      timeout: 10000,
    }
  );

  const payload = unwrapJsonPayload(response.data);
  const list = extractCommonCgiSongs(payload);
  const total = Number(payload.sum || list.length);
  const data = list.map((item) => formatMusicItem(item));

  return {
    isEnd: total <= currentPage * PAGE_SIZE || list.length < PAGE_SIZE,
    data,
  };
}

async function searchAlbum(query, page) {
  return searchByType(query, page, SEARCH_TYPES.album, formatAlbumItem, ["albums"]);
}

async function searchArtist(query, page) {
  return searchByType(query, page, SEARCH_TYPES.artist, formatArtistItem, ["artists"]);
}

async function searchSheet(query, page) {
  return searchByType(query, page, SEARCH_TYPES.sheet, formatSheetItem, ["playlists"]);
}

async function searchLyric(query, page) {
  return searchMusic(query, page);
}

async function getAlbumInfo(albumItem) {
  try {
    const data = await requestPage("albumDetail", {
      id: albumItem.id,
      device: "desktop",
    });
    const album = data.albumTracks || {};
    const albumCover = firstImage(album) || albumItem.artwork || "";
    const musicList = extractTrackList(album.tracks || album).map((item) =>
      formatMusicItem(item, {
        album: safeDecodeText(album.name || albumItem.title || ""),
        albumId: album.id || albumItem.id,
        // Prefer per-track images; fall back to album cover
        artwork: firstImage(item) || albumCover,
      })
    );
    return {
      albumItem: {
        ...albumItem,
        ...formatAlbumItem(album),
        description: safeDecodeText(album.description || albumItem.description || ""),
      },
      // No per-track network enrich here — keeps album open reliable
      musicList,
    };
  } catch (e) {
    console.error("[JOOX] getAlbumInfo failed:", e && e.message);
    return {
      albumItem,
      musicList: [],
    };
  }
}

async function getArtistDetail(artistItem) {
  const id = artistItem && (artistItem.id || artistItem.singerMID || artistItem.mid);
  if (!id) {
    return {};
  }
  // Retry once: artistDetail occasionally returns empty artistTracks
  let last = {};
  for (let attempt = 0; attempt < 2; attempt++) {
    last = await requestPage("artistDetail", {
      id,
      device: "desktop",
    });
    const trackCount = extractTrackList(
      (last.artistTracks && last.artistTracks.tracks) || last.artistTracks
    ).length;
    if (trackCount > 0 || (last.artistInfo && last.artistInfo.id)) {
      return last;
    }
    if (attempt === 0) {
      await sleep(300);
    }
  }
  return last;
}

/** 作者头像/简介（作者页 Header） */
async function getArtistInfo(artistItem) {
  if (!artistItem || !artistItem.id) return null;
  try {
    const data = await getArtistDetail(artistItem);
    const formatted = formatArtistItem(data.artistInfo || data);
    if (!formatted.id) {
      formatted.id = String(artistItem.id);
    }
    if (!formatted.name) {
      formatted.name = artistItem.name || "";
    }
    // Keep any avatar already known if API omitted images
    if (!formatted.avatar && artistItem.avatar) {
      formatted.avatar = artistItem.avatar;
    }
    return formatted;
  } catch (e) {
    console.error("[JOOX] 获取歌手详情失败:", e && e.message);
    return null;
  }
}

async function getArtistWorks(artistItem, page, type) {
  if (page > 1) return { isEnd: true, data: [] };
  try {
    const data = await getArtistDetail(artistItem);

    if (type === "album") {
      const albums = extractList(data, [
        "artistAlbums.albums.items",
        "artistAlbums.items",
      ]);
      return {
        isEnd: true,
        data: albums.map(formatAlbumItem),
      };
    }

    let tracks = extractTrackList(
      data.artistTracks && data.artistTracks.tracks
    );
    if (!tracks.length) {
      tracks = extractTrackList(data.artistTracks);
    }

    // List load must be fast: format only. songmid/quality sizes via getMusicInfo on play.
    const musicList = tracks.map((item) =>
      formatMusicItem(item, {
        artwork: firstImage(item),
      })
    );

    return {
      isEnd: true,
      data: musicList,
    };
  } catch (e) {
    console.error("[JOOX] getArtistWorks failed:", e && e.message, artistItem && artistItem.id);
    return { isEnd: true, data: [] };
  }
}

async function getMusicSheetInfo(sheet, page) {
  const currentPage = page || 1;
  try {
    const data = await requestPage("playlistDetail", {
      id: sheet.id,
      index: (currentPage - 1) * DETAIL_PAGE_SIZE,
      num: DETAIL_PAGE_SIZE,
    });
    const detail = data.playlists || {};
    const tracks = extractTrackList(detail.tracks || detail);
    const total = Number(
      (detail.tracks && detail.tracks.total_count) ||
        detail.track_count ||
        tracks.length
    );

    return {
      ...formatSheetItem({ ...sheet, ...detail }),
      isEnd:
        total <= currentPage * DETAIL_PAGE_SIZE ||
        tracks.length < DETAIL_PAGE_SIZE,
      // Avoid bulk getMusicInfo — playlist can be large and flaky
      musicList: tracks.map((item) => formatMusicItem(item)),
    };
  } catch (e) {
    console.error("[JOOX] getMusicSheetInfo failed:", e && e.message);
    return {
      ...formatSheetItem(sheet),
      isEnd: true,
      musicList: [],
    };
  }
}

async function importMusicSheet(urlLike) {
  let id = "";
  const text = String(urlLike || "").trim();
  id =
    (text.match(/\/playlist\/([^/?#]+)/i) || [])[1] ||
    (text.match(/[?&](?:playlistId|id)=([^&#]+)/i) || [])[1] ||
    (/^[A-Za-z0-9+/_-]+={0,2}$/.test(text) ? text : "");
  if (!id) return [];

  const importedId = decodeURIComponent(id);
  const info = await getMusicSheetInfo({ id: importedId }, 1);
  const musicList = info.musicList || [];
  return {
    ...info,
    id: String(info.id || importedId),
    worksNum: Number(info.worksNum || info.musicCount) || musicList.length,
    musicList,
  };
}

async function getRecommendSheetTags() {
  const data = await requestPage("playlistBrowse", {});
  const categories = extractList(data, ["playlistCategories.categories"]);
  const groups = categories.map((category) => ({
    title: safeDecodeText(category.category_name || category.name || ""),
    data: (category.tag_list || category.itemlist || []).map((tag) => ({
      id: String(tag.tag_id || tag.id || ""),
      title: safeDecodeText(tag.tag_name || tag.name || ""),
    })),
  }));

  const allTag = { id: "all", title: "全部" };
  return {
    pinned: [allTag].concat(groups.map((group) => group.data[0]).filter(Boolean)),
    data: [{ title: "推荐", data: [allTag] }].concat(groups),
  };
}

async function getRecommendSheetsByTag(tag, page) {
  const currentPage = page || 1;
  const tagId = (tag && tag.id) || "all";
  const response = await axios.get(`${OPEN_API_BASE}/openjoox/v1/tag/${encodeURIComponent(tagId)}/playlists`, {
    params: pageParams({
      index: (currentPage - 1) * PAGE_SIZE,
      num: PAGE_SIZE,
    }),
    headers: DEFAULT_HEADERS,
    timeout: 10000,
  });
  const playlists = response.data && response.data.playlists ? response.data.playlists : {};
  const list = playlists.items || [];
  const total = Number(playlists.total_count || list.length);
  return {
    isEnd: total <= currentPage * PAGE_SIZE || list.length < PAGE_SIZE,
    data: list.map(formatSheetItem),
  };
}

async function getTopLists() {
  const data = await requestPage("chartlist", { device: "desktop" });
  const charts = extractList(data, ["topcharts.data"]);
  return [
    {
      title: "JOOX",
      data: charts.map(formatTopListItem),
    },
  ];
}

async function getTopListDetail(topListItem) {
  const data = await requestPage("chartDetail", { id: topListItem.id });
  const topLists = extractList(data, ["topCharts.toplists", "topcharts.data"]);
  const matched =
    topLists.find((item) => String(item.id) === String(topListItem.id)) ||
    topLists[0] ||
    {};
  const tracks = extractTrackList(
    matched.song_list ||
      (matched.track_list && matched.track_list.tracks) ||
      matched.tracks
  );
  return {
    ...topListItem,
    ...formatTopListItem({ ...topListItem, ...matched }),
    musicList: tracks.map((item) => formatMusicItem(item)),
  };
}

/**
 * Album/artist list items often only have has_hq flags (no kbps_map).
 * commonCgi search returns full n128Size/size320/kbps_map — match by songmid/title.
 */
async function fetchQualitiesFromSearch(musicItem) {
  const title = musicItem && (musicItem.title || musicItem.msong);
  if (!title) return null;
  try {
    const page = await searchMusic(title, 1);
    const list = (page && page.data) || [];
    if (!list.length) return null;

    const mid = musicItem.songmid;
    let match = null;
    if (mid) {
      match = list.find((item) => item.songmid && item.songmid === mid);
    }
    if (!match && musicItem.id) {
      const id = String(musicItem.id);
      match = list.find(
        (item) =>
          String(item.id || "") === id ||
          String(item.encodeSongId || "") === id ||
          String(item.songid || "") === id
      );
    }
    if (!match) {
      const artistHint = String(musicItem.artist || "")
        .split(",")[0]
        .trim();
      match = list.find(
        (item) =>
          item.title === title &&
          (!artistHint || String(item.artist || "").includes(artistHint))
      );
    }
    if (!match) {
      match = list.find((item) => item.title === title) || list[0];
    }
    if (match && hasQualitySizes(match.qualities)) {
      return match;
    }
  } catch (e) {
    // ignore
  }
  return null;
}

async function getMusicInfo(musicBase) {
  if (!musicBase || !musicBase.id) return null;

  const hasSizes = hasQualitySizes(musicBase.qualities);
  const hasQualities = hasAnyQualities(musicBase.qualities);
  const hasDuration = Number(musicBase.duration) > 30; // > free-preview length
  const hasArtwork = !!(musicBase.artwork || musicBase.coverImg);
  if (resolveMediaMid(musicBase) && hasSizes && hasDuration && hasArtwork) {
    return musicBase;
  }

  const songId = musicBase.encodeSongId || musicBase.id;
  // Always keep musicBase as fallback so artwork/duration/singerList/sizes are not wiped.
  let merged = musicBase;

  // openjoox2 track: songmid + has_hq (sizes usually absent)
  try {
    const info = await getTrackInfo(songId);
    if (hasMusicInfoPayload(info)) {
      merged = formatMusicItem(info, merged);
    }
  } catch (error) {
    // ignore
  }

  // web_get_songinfo may work in some regions for size128/size320/kbps_map
  try {
    const webInfo = await getWebSongInfo(songId);
    if (hasMusicInfoPayload(webInfo)) {
      merged = formatMusicItem(webInfo, merged);
    }
  } catch (e) {
    // ignore
  }

  // Still no sizes → commonCgi search has full kbps_map (best source for size)
  if (!hasQualitySizes(merged.qualities)) {
    const found = await fetchQualitiesFromSearch(merged);
    if (found) {
      merged = {
        ...merged,
        songmid: merged.songmid || found.songmid,
        encodeSongId: merged.encodeSongId || found.encodeSongId || merged.id,
        qualities: mergeQualities(found.qualities, merged.qualities),
        duration: merged.duration || found.duration,
        artwork: merged.artwork || found.artwork,
      };
    }
  }

  // Do NOT re-format without fallback — that clears artwork when only .artwork is set.
  return merged;
}

function parseVkey(xml, filename) {
  const itemRe = new RegExp(
    `<item\\s+[^>]*name=["']${escapeRegExp(filename)}["'][^>]*>([\\s\\S]*?)<\\/item>`,
    "i"
  );
  const itemMatch = String(xml).match(itemRe);
  if (itemMatch && trimCdata(itemMatch[1])) return trimCdata(itemMatch[1]);

  const vkeyMatch = String(xml).match(/<vkey>([\s\S]*?)<\/vkey>/i);
  return vkeyMatch ? trimCdata(vkeyMatch[1]) : "";
}

function parseServer(xml) {
  const serverRe = /<server>([\s\S]*?)<\/server>/gi;
  let match;
  while ((match = serverRe.exec(String(xml))) !== null) {
    const server = trimCdata(match[1]);
    if (server) return server;
  }
  return "";
}

function getPako() {
  if (pakoInstance) return pakoInstance;
  if (typeof pako !== "undefined" && pako && typeof pako.inflate === "function") {
    pakoInstance = pako;
    return pakoInstance;
  }
  pakoInstance = require("pako");
  return pakoInstance;
}

function bytesToText(bytes) {
  if (!bytes) return "";
  try {
    if (typeof TextDecoder !== "undefined") {
      return new TextDecoder("utf-8").decode(bytes);
    }
  } catch (error) {}

  let result = "";
  const chunkSize = 8192;
  for (let offset = 0; offset < bytes.length; offset += chunkSize) {
    const chunk = bytes.subarray(offset, offset + chunkSize);
    result += String.fromCharCode.apply(null, Array.prototype.slice.call(chunk));
  }
  try {
    return decodeURIComponent(escape(result));
  } catch (error) {
    return result;
  }
}

function payloadToBytes(payload) {
  if (!payload) return new Uint8Array(0);
  if (payload instanceof Uint8Array) return payload;
  if (typeof ArrayBuffer !== "undefined" && payload instanceof ArrayBuffer) {
    return new Uint8Array(payload);
  }
  if (payload.buffer && typeof ArrayBuffer !== "undefined" && payload.buffer instanceof ArrayBuffer) {
    return new Uint8Array(payload.buffer, payload.byteOffset || 0, payload.byteLength || payload.length || 0);
  }
  if (typeof payload === "string") {
    const bytes = new Uint8Array(payload.length);
    for (let index = 0; index < payload.length; index += 1) {
      bytes[index] = payload.charCodeAt(index) & 0xff;
    }
    return bytes;
  }
  return new Uint8Array(0);
}

function indexOfXml(bytes) {
  const target = [0x3c, 0x3f, 0x78, 0x6d, 0x6c];
  for (let index = 0; index <= bytes.length - target.length; index += 1) {
    let matched = true;
    for (let offset = 0; offset < target.length; offset += 1) {
      if (bytes[index + offset] !== target[offset]) {
        matched = false;
        break;
      }
    }
    if (matched) return index;
  }
  return -1;
}

function decodeMusicExpressPayload(payload) {
  const bytes = payloadToBytes(payload);
  const xmlStart = indexOfXml(bytes);
  if (xmlStart >= 0) return bytesToText(bytes.subarray(xmlStart));

  for (let offset = 0; offset < Math.min(16, bytes.length); offset += 1) {
    if (bytes[offset] !== 0x78) continue;
    try {
      return getPako().inflate(bytes.subarray(offset), { to: "string" });
    } catch (error) {
      // Try the next possible compressed payload header.
    }
  }

  return bytesToText(bytes);
}

function buildMusicExpressBody(filename) {
  return `<?xml version="1.0" encoding="utf-8"?>
<root>
  <uid>3597552139</uid>
  <sid>201701022335383597552139</sid>
  <v>90</v>
  <cv>70003</cv>
  <ct>1</ct>
  <OpenUDID>0</OpenUDID>
  <mcc>460</mcc>
  <mnc>01</mnc>
  <br>0</br>
  <chid>001</chid>
  <webp>0</webp>
  <gray>0</gray>
  <patch>105</patch>
  <jailbreak>0</jailbreak>
  <nettype>2</nettype>
  <qq>0</qq>
  <authst></authst>
  <localvip>2</localvip>
  <cid>352</cid>
  <platform>ios</platform>
  <musicname>${escapeXML(filename)}</musicname>
  <downloadfrom>0</downloadfrom>
</root>`;
}

async function getMediaSource(musicItem, quality) {
  const normalizedQuality = QUALITY_MAP[quality] ? quality : "320k";
  const qualityInfo = QUALITY_MAP[normalizedQuality];
  const fullInfo = await getMusicInfo(musicItem);
  const mediaMid = resolveMediaMid(fullInfo || musicItem);

  if (!mediaMid) {
    throw new Error("JOOX songmid not found");
  }

  const filename = `${qualityInfo.header}${mediaMid}${qualityInfo.ext}`;
  const response = await axios.post(MUSIC_EXPRESS_URL, buildMusicExpressBody(filename), {
    headers: {
      "User-Agent": "JOOX 70003(android 10)",
      "Content-Type": "application/xml",
    },
    responseType: "arraybuffer",
    timeout: 10000,
    transformResponse: [(data) => data],
  });

  const xml = decodeMusicExpressPayload(response.data);
  const vkey = parseVkey(xml, filename);
  const server = parseServer(xml);
  if (!server || !vkey) return null;

  return {
    url: `${server.replace(/\/+$/, "")}/${filename}?vkey=${vkey}&uin=0&guid=0`,
    quality: normalizedQuality,
    headers: AUDIO_HEADERS,
  };
}

function normalizeRequestedVideoHeight(videoQuality) {
  const value = String(videoQuality || "1080p").toLowerCase().trim();
  if (value === "4k" || value === "uhd") return 2160;
  const height = Number(value.replace(/p$/, ""));
  return Number.isFinite(height) && height > 0 ? height : 1080;
}

function parseJooxVideoHeight(resolution) {
  const match = String(resolution || "").toLowerCase().match(/(\d{3,4})p?/);
  return match ? Number(match[1]) : 0;
}

function pickJooxMvStream(playUrls, requestedQuality) {
  const available = (Array.isArray(playUrls) ? playUrls : [])
    .map((stream) => ({ stream, height: parseJooxVideoHeight(stream?.resolution) }))
    .filter(({ stream, height }) => height > 0 && typeof stream?.play_url === "string" && stream.play_url)
    .sort((a, b) => a.height - b.height);
  if (!available.length) return null;

  const targetHeight = normalizeRequestedVideoHeight(requestedQuality);
  return available.find(({ height }) => height === targetHeight)
    || available.filter(({ height }) => height <= targetHeight).pop()
    || available[0];
}

function getJooxVideoExpiresAt(url) {
  try {
    const expires = Number(new URL(String(url)).searchParams.get("t"));
    if (!Number.isFinite(expires) || expires <= 0) return undefined;
    return expires > 1e12 ? expires : expires * 1000;
  } catch (error) {
    return undefined;
  }
}

async function getMvSource(musicItem, videoQuality = "1080p") {
  const rawMv = musicItem?.mv;
  const videoId = musicItem?.mvId
    || musicItem?.vid
    || (rawMv && typeof rawMv === "object" ? (rawMv.vid || rawMv.id) : rawMv);
  if (!videoId || String(videoId) === "0") return null;

  try {
    const options = getUserOptions();
    const response = await axios.get(
      `${OPEN_API_BASE}/openjoox/v1/video/${encodeURIComponent(String(videoId))}`,
      {
        params: {
          country: options.country,
          lang: options.lang,
          disable_cache: 1,
          t: Date.now(),
        },
        headers: DEFAULT_HEADERS,
        timeout: 20000,
        validateStatus: () => true,
      }
    );
    const payload = response?.data?.data || response?.data;
    if (!payload || Number(payload.error_code || 0) !== 0) return null;

    const playUrls = Array.isArray(payload.play_urls)
      ? payload.play_urls
      : (Array.isArray(payload.videos)
        ? payload.videos.map((video) => ({
          play_url: video?.play_url || video?.url,
          resolution: video?.resolution || video?.quality || video?.label,
        }))
        : []);
    const selected = pickJooxMvStream(playUrls, videoQuality);
    if (!selected) return null;
    const rawUrl = selected.stream.play_url;
    const url = /^http:\/\//i.test(rawUrl) ? rawUrl.replace(/^http:/i, "https:") : rawUrl;
    return {
      url,
      headers: {
        Referer: "https://www.joox.com/",
        "User-Agent": DEFAULT_HEADERS["User-Agent"],
      },
      userAgent: DEFAULT_HEADERS["User-Agent"],
      videoQuality: selected.stream.resolution || `${selected.height}p`,
      mimeType: "video/mp4",
      duration: Number(payload.duration) > 0 ? Number(payload.duration) : undefined,
      width: Number(payload.width) > 0 ? Number(payload.width) : undefined,
      height: selected.height,
      expiresAt: getJooxVideoExpiresAt(rawUrl),
    };
  } catch (error) {
    console.error(`[JOOX] 获取 MV 播放源错误: ${error.message}`);
    return null;
  }
}

function findLyricText(payload) {
  if (!payload || typeof payload !== "object") return "";
  const direct = directLyricText(payload);
  if (direct) return direct;

  for (const key of Object.keys(payload)) {
    const value = payload[key];
    if (value && typeof value === "object") {
      const found = findLyricText(value);
      if (found) return found;
    }
  }
  return "";
}

async function getLyric(musicItem) {
  if (musicItem.rawLrc) return { rawLrc: decodeBase64Content(musicItem.rawLrc) };

  try {
    const data = await getTrackInfo(musicItem.encodeSongId || musicItem.id);
    const rawLrc = findLyricText(data);
    return { rawLrc: rawLrc || "" };
  } catch (error) {
    return { rawLrc: "" };
  }
}

async function importMusicItem(urlLike) {
  let id = "";
  const text = String(urlLike || "").trim();

  id =
    (text.match(/\/single\/([^/?#]+)/i) || [])[1] ||
    (text.match(/[?&](?:songid|id)=([^&#]+)/i) || [])[1] ||
    (/^\d+$/.test(text) || /^[A-Za-z0-9+/_-]+={0,2}$/.test(text) ? text : "");

  if (!id) return null;
  id = encodeSongId(decodeURIComponent(id));
  return getMusicInfo({ id, encodeSongId: id });
}

module.exports = {
  platform: "JOOX",
  author: "Toskysun",
  version: "2.0.9",
  appVersion: ">0.1.0-alpha.0",
  srcUrl: "https://music.cwo.cc.cd/plugins/joox.js",
  cacheControl: "no-cache",
  primaryKey: ["id", "encodeSongId", "songmid"],
  supportedQualities: ["128k", "192k", "320k", "flac", "hires", "atmos", "master"],
  supportedVideoQualities: ["180p", "360p", "720p", "1080p"],
  supportedSearchType: ["music", "album", "sheet", "artist", "lyric"],
  userVariables: [
    {
      key: "country",
      name: "Country",
      hint: "JOOX region, default hk",
    },
    {
      key: "lang",
      name: "Language",
      hint: "JOOX language, default zh_CN",
    },
  ],
  hints: {
    importMusicItem: [
      "Paste a JOOX single URL, encrypted song id, or numeric song id.",
      "If search is empty, try setting country to th, hk, or my.",
    ],
  },
  async search(query, page, type) {
    if (type === "music") return searchMusic(query, page);
    if (type === "album") return searchAlbum(query, page);
    if (type === "sheet") return searchSheet(query, page);
    if (type === "artist") return searchArtist(query, page);
    if (type === "lyric") return searchLyric(query, page);
    return { isEnd: true, data: [] };
  },
  getMediaSource,
  getMvSource,
  getMusicInfo,
  getLyric,
  getAlbumInfo,
  getArtistWorks,
  getArtistInfo,
  importMusicSheet,
  getMusicSheetInfo,
  getRecommendSheetTags,
  getRecommendSheetsByTag,
  getTopLists,
  getTopListDetail,
  importMusicItem,
};
