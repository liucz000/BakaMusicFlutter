//! Node/browser API shims for plugin scripts.
//!
//! LX and MusicFree plugins are written against a Node-ish environment. They do
//! not get one from QuickJS, so every API they touch has to be provided here.
//!
//! # The inventory
//!
//! Compatibility modules available to externally installed scripts:
//!
//! | JS the scripts use | Shim | Notes |
//! |---|---|---|
//! | `axios` (get/post/getUri/bare-config, binary request bodies) | `shim::http` + JS wrapper | reqwest; getUri and byte-exact Buffer bodies are used by signed media requests. JSON bodies are parsed even under `text/plain` content-type. |
//! | `crypto-js` (MD5, SHA1, SHA256, HmacSHA256, AES ECB/CBC Pkcs7, enc.*) | `shim::crypto` + JS wrapper | RustCrypto behind a hex boundary; NIST vectors in tests. |
//! | `cheerio` (`load`, `$`, text/attr/children/find/each/map/toArray/first) | pure JS mini-DOM in `shim::js` | single-compound selectors only; `map` returns a chainable collection. |
//! | `pako.inflate` (1 site, KRC lyrics) | `flate2` zlib inflate | `{to:'string'}` only. |
//! | `he.decode` (34 sites) | `html-escape` | decode only. |
//! | `qs.stringify` (9 sites, flat maps) | pure JS | |
//! | `dayjs.unix(..).format("YYYY-MM-DD")` (2 sites) | pure JS | token subset. |
//! | `big-integer` (`bigInt(str,16).modPow(..)`, weapi RSA) | pure JS over native BigInt | |
//! | `buffer` (Node Buffer byte APIs, copy/views, integer/BigInt/float I/O, encodings, search/compare) | pinned MIT `buffer` compatibility module over Uint8Array | Same module is exposed by `require('buffer')` and the global Buffer. |
//! | `TextEncoder`, `URLSearchParams`, `btoa`/`atob`, `setTimeout` (1 site) | pure JS + `futures-timer` | |
//!
//! Each shim exists because the inventory row above exists; if a row loses
//! its last caller, remove the shim in the same change.
//!
//! # Not provided (on purpose)
//!
//! - crypto-js passphrase-string AES keys (EVP_BytesToKey): no script uses
//!   them; the shim throws instead of guessing a KDF.
//! - axios interceptors/create: no script uses them.
//! - cheerio beyond the listed subset: unsupported calls throw loudly.
//!
//! # The loader contract is not a shim
//!
//! A serving endpoint may prepend `UPDATE_URL` and a generated
//! `requestMusicUrl` to an externally installed script.
//! That injection lives on [`crate::PluginHost::load_script_with_prelude`],
//! not here — it is a load-time contract of the scripts, with the caller
//! choosing the source configuration.

mod buffer;
mod cancellation;
mod crypto;
mod http;
pub mod js;
mod lx_http;
pub(crate) mod qrc;
pub(crate) mod storage;
mod timers;
mod web;
mod v2_native;
mod v2_sm3;

use std::time::Duration;

use baka_core::{BakaError, Result};
use rquickjs::{Ctx, Exception, function::Func};

pub use http::HttpShim;

/// Install every shim into a fresh context.
pub fn install(ctx: &Ctx<'_>) -> Result<()> {
    install_with_network(ctx, crate::lx_network::LxNetwork::default())
}

pub(crate) fn install_with_network(
    ctx: &Ctx<'_>,
    network: crate::lx_network::LxNetwork,
) -> Result<()> {
    install_scoped(ctx, network, crate::call_scope::CallScopes::default())
}

pub(crate) fn install_scoped(
    ctx: &Ctx<'_>,
    network: crate::lx_network::LxNetwork,
    scopes: crate::call_scope::CallScopes,
) -> Result<()> {
    js::install_baka_namespace(ctx)
        .map_err(|e| BakaError::js("<shim>", format!("namespace install failed: {e}")))?;

    install_crypto(ctx)
        .map_err(|e| BakaError::js("<shim>", format!("crypto install failed: {e}")))?;
    install_misc(ctx).map_err(|e| BakaError::js("<shim>", format!("misc install failed: {e}")))?;
    v2_native::install(ctx).map_err(|e|BakaError::js("<v2-sdk>",e.to_string()))?;
    HttpShim::with_network(network.clone())
        .install_scoped(ctx, scopes.clone())
        .map_err(|e| BakaError::js("<shim>", format!("http install failed: {e}")))?;
    lx_http::install(ctx, network, scopes.clone())
        .map_err(|e| BakaError::js("<shim>", format!("LX HTTP install failed: {e}")))?;
    timers::install(ctx, scopes)
        .map_err(|e| BakaError::js("<shim>", format!("timer install failed: {e}")))?;

    ctx.eval::<(), _>(buffer::SHIM_JS)
        .map_err(|e| BakaError::js("<shim>", format!("Buffer shim failed: {e}")))?;
    ctx.eval::<(), _>(js::SHIM_JS)
        .map_err(|e| BakaError::js("<shim>", format!("js shim failed: {e}")))?;
    web::install(ctx)
        .map_err(|e| BakaError::js("<shim>", format!("web globals install failed: {e}")))?;
    Ok(())
}

/// Native services only: no npm/CommonJS compatibility packages or LX runtime.
pub(crate) fn install_v2_scoped(
    ctx: &Ctx<'_>,
    network: crate::lx_network::LxNetwork,
    scopes: crate::call_scope::CallScopes,
) -> Result<()> {
    let install = || -> rquickjs::Result<()> {
        js::install_baka_namespace(ctx)?;
        install_crypto(ctx)?;
        install_misc(ctx)?;
        v2_native::install(ctx)?;
        web::install(ctx)?;
        HttpShim::with_network(network).install_scoped(ctx, scopes.clone())?;
        timers::install(ctx,scopes)?;
        ctx.eval::<(), _>(include_str!("../v2_bridge.js"))?;
        Ok(())
    };
    install().map_err(|e| BakaError::js("<v2-sdk>", e.to_string()))
}

/// Map a host-side error to a raised JS exception with the message intact.
fn raise(ctx: &Ctx<'_>, err: BakaError) -> rquickjs::Error {
    Exception::throw_message(ctx, &err.to_string())
}

fn install_crypto(ctx: &Ctx<'_>) -> rquickjs::Result<()> {
    let globals = ctx.globals();
    let baka: rquickjs::Object = globals.get("__baka")?;

    baka.set(
        "random_bytes",
        Func::from(|ctx: Ctx<'_>, size: usize| {
            if size > 1024 * 1024 {
                return Err(Exception::throw_message(
                    &ctx,
                    "randomBytes size exceeds 1 MB",
                ));
            }
            let mut bytes = vec![0u8; size];
            getrandom::fill(&mut bytes)
                .map_err(|e| Exception::throw_message(&ctx, &e.to_string()))?;
            Ok(hex::encode(bytes))
        }),
    )?;
    baka.set(
        "md5",
        Func::from(|ctx: Ctx<'_>, data_hex: String| {
            crypto::md5_hex(&data_hex).map_err(|e| raise(&ctx, e))
        }),
    )?;
    baka.set(
        "sha1",
        Func::from(|ctx: Ctx<'_>, data_hex: String| {
            crypto::sha1_hex(&data_hex).map_err(|e| raise(&ctx, e))
        }),
    )?;
    baka.set(
        "sha256",
        Func::from(|ctx: Ctx<'_>, data_hex: String| {
            crypto::sha256_hex(&data_hex).map_err(|e| raise(&ctx, e))
        }),
    )?;
    baka.set(
        "hmac_sha256",
        Func::from(|ctx: Ctx<'_>, key_hex: String, data_hex: String| {
            crypto::hmac_sha256_hex(&key_hex, &data_hex).map_err(|e| raise(&ctx, e))
        }),
    )?;
    baka.set(
        "aes_encrypt",
        Func::from(
            |ctx: Ctx<'_>,
             mode: String,
             key_hex: String,
             iv_hex: String,
             data_hex: String,
             padding: String| {
                crypto::aes_encrypt_hex(&mode, &key_hex, &iv_hex, &data_hex, &padding)
                    .map_err(|e| raise(&ctx, e))
            },
        ),
    )?;
    baka.set(
        "aes_decrypt",
        Func::from(
            |ctx: Ctx<'_>,
             mode: String,
             key_hex: String,
             iv_hex: String,
             data_hex: String,
             padding: String| {
                crypto::aes_decrypt_hex(&mode, &key_hex, &iv_hex, &data_hex, &padding)
                    .map_err(|e| raise(&ctx, e))
            },
        ),
    )?;
    Ok(())
}

fn install_misc(ctx: &Ctx<'_>) -> rquickjs::Result<()> {
    let globals = ctx.globals();
    let baka: rquickjs::Object = globals.get("__baka")?;

    baka.set(
        "deflate_zlib",
        Func::from(|ctx: Ctx<'_>, data: String| {
            use std::io::Write;
            let bytes =
                hex::decode(data).map_err(|e| Exception::throw_message(&ctx, &e.to_string()))?;
            let mut encoder =
                flate2::write::ZlibEncoder::new(Vec::new(), flate2::Compression::default());
            encoder
                .write_all(&bytes)
                .map_err(|e| Exception::throw_message(&ctx, &e.to_string()))?;
            encoder
                .finish()
                .map(hex::encode)
                .map_err(|e| Exception::throw_message(&ctx, &e.to_string()))
        }),
    )?;
    baka.set(
        "lyric_parse",
        Func::from(
            |ctx: Ctx<'_>,
             raw: String,
             translation: Option<String>,
             romanization: Option<String>,
             artist: Option<String>| {
                crate::lyric_native::parse(
                    &raw,
                    translation.as_deref(),
                    romanization.as_deref(),
                    artist.as_deref(),
                )
                .and_then(|lines| {
                    let download_lrc =
                        crate::lyric_native::export::format(&lines, &raw, &Default::default());
                    serde_json::to_string(&serde_json::json!({
                        "parsedLines": lines,
                        "downloadLrc": download_lrc,
                        "systemLrc": crate::lyric_native::export::system_lrc(&lines),
                    }))
                    .map_err(|e| e.to_string())
                })
                .map_err(|e| Exception::throw_message(&ctx, &e))
            },
        ),
    )?;
    baka.set(
        "lyric_decode",
        Func::from(|ctx: Ctx<'_>, text: String| {
            qrc::decode(&text).map_err(|e| Exception::throw_message(&ctx, &e))
        }),
    )?;
    baka.set(
        "html_decode",
        Func::from(|_ctx: Ctx<'_>, text: String| {
            html_escape::decode_html_entities(&text).into_owned()
        }),
    )?;
    baka.set(
        "inflate_zlib",
        Func::from(|ctx: Ctx<'_>, hex_data: String, to_string: bool| {
            inflate_zlib(&hex_data, to_string).map_err(|e| raise(&ctx, e))
        }),
    )?;
    baka.set(
        "text_decode",
        Func::from(|ctx: Ctx<'_>, hex_data: String, encoding: String| {
            text_decode(&hex_data, &encoding).map_err(|e| raise(&ctx, e))
        }),
    )?;
    baka.set(
        "delay",
        Func::from(rquickjs::function::Async(|ms: i64| async move {
            futures_timer::Delay::new(Duration::from_millis(ms.clamp(0, 60_000) as u64)).await;
        })),
    )?;
    Ok(())
}

/// TextDecoder backend. encoding_rs natively speaks gb18030/gbk — the reason
/// kw's word-by-word lyrics decode correctly here while Hermes needed a
/// hand-rolled decoder.
fn text_decode(hex_data: &str, encoding: &str) -> Result<String> {
    use encoding_rs::Encoding;

    let data = hex::decode(hex_data.trim())
        .map_err(|e| BakaError::Decode(format!("bad hex input: {e}")))?;
    let label = if encoding.trim().is_empty() {
        "utf-8"
    } else {
        encoding.trim()
    };
    let enc = Encoding::for_label(label.as_bytes())
        .ok_or_else(|| BakaError::Decode(format!("unsupported encoding `{label}`")))?;
    // Windows code page alias for the CJK fallback path.
    // decode 返回 (Cow, encoding_used, had_errors)；文本取第一项。
    let (text, _, _) = if label.eq_ignore_ascii_case("cp936") {
        encoding_rs::GBK.decode(&data)
    } else {
        enc.decode(&data)
    };
    Ok(text.into_owned())
}

/// pako.inflate backend: zlib-format decompression. `{to:'string'}` returns
/// the UTF-8 text; otherwise hex of the raw bytes.
fn inflate_zlib(hex_data: &str, to_string: bool) -> Result<String> {
    use std::io::Read;

    let data = hex::decode(hex_data.trim())
        .map_err(|e| BakaError::Decode(format!("bad hex input: {e}")))?;
    let decoder = flate2::read::ZlibDecoder::new(&data[..]);
    let mut decoder = decoder.take(16 * 1024 * 1024 + 1);
    let mut out = Vec::new();
    decoder
        .read_to_end(&mut out)
        .map_err(|e| BakaError::Decode(format!("inflate failed: {e}")))?;
    if out.len() > 16 * 1024 * 1024 {
        return Err(BakaError::Decode("inflate exceeds 16 MB".into()));
    }
    if to_string {
        Ok(String::from_utf8_lossy(&out).into_owned())
    } else {
        Ok(hex::encode(&out))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn inflate_zlib_round_trip() {
        let compressed = {
            let mut enc =
                flate2::write::ZlibEncoder::new(Vec::new(), flate2::Compression::default());
            std::io::Write::write_all(
                &mut enc,
                "[00:01.500]hello lyric line\n[00:02.000]second".as_bytes(),
            )
            .unwrap();
            enc.finish().unwrap()
        };
        let out = inflate_zlib(&hex::encode(&compressed), true).unwrap();
        assert_eq!(out, "[00:01.500]hello lyric line\n[00:02.000]second");
    }

    #[test]
    fn html_decode() {
        assert_eq!(
            html_escape::decode_html_entities("a &amp; b &#x27;c&#39;").as_ref(),
            "a & b 'c'"
        );
    }
}
