//! QuickJS host for BakaMusic plugins.
//!
//! # Why QuickJS instead of reimplementing the protocols
//!
//! Two earlier attempts at this app died the same way: they deferred "get a
//! real playable URL" until last and never got there. Reimplementing one
//! platform's protocol natively costs 1000-1900 lines and has to be redone per
//! platform. The existing LX / MusicFree / baka-plugins scripts already do it,
//! and they are maintained by other people. Running them is strictly cheaper
//! than replacing them.
//!
//! # Isolation model
//!
//! One [`rquickjs::AsyncRuntime`] **and** one [`rquickjs::AsyncContext`] per
//! plugin. MusicFree runs every plugin in one Hermes global with a
//! `Function('return ...')` wrapper, and its notes record four bugs that fall
//! straight out of that choice:
//!
//! - nested `Function` wrappers hang on large plugins,
//! - `env` / `process` passed as parameters collide with a plugin's own `let`,
//! - plugins share one global, so globals must be rebound before every call,
//! - Hermes has no gb18030, so Kuwo lyrics arrive as mojibake.
//!
//! A real context per plugin removes the first three by construction, and
//! `encoding_rs` removes the fourth.
//!
//! # Status
//!
//! **M0 gate: passed.** `cargo test -p baka-plugin-host --test acceptance`
//! runs the six harvested scripts end to end: `search("晴天")` →
//! `getMediaSource(..., "128k")` → a real, playable URL from all six
//! platforms (netease, QQ, kugou, kuwo, migu, bilibili). The gate required
//! three.
//!
//! What made it work:
//! - shims for the whole surface the scripts use (`axios`, `crypto-js`,
//!   `cheerio`, `qs`, `he`, `dayjs`, `pako`, `buffer`, `big-integer`,
//!   `TextEncoder`, `btoa`, `setTimeout`) — see `shim::mod` for the audit;
//! - the baka-plugins loader contract (`load_script_with_prelude`): those
//!   scripts are the server's serving variants and expect `UPDATE_URL` plus
//!   a generated `requestMusicUrl` to be prepended;
//! - a JSON-lookalike fallback in the HTTP shim, because netease weapi ships
//!   JSON bodies as `text/plain` and the scripts index straight into
//!   `res.result`.
//!
//! Next: `baka-ffi` (flutter_rust_bridge + cargokit) exposes this to Flutter
//! — M1. That crate is still deliberately absent until the first real FFI
//! call exists.

mod call_scope;
mod host;
mod http_client;
mod lifecycle;
pub mod lx_network;
pub mod shim;
pub mod workspace_transport;

pub use host::{PluginHost, ScriptId};
pub use http_client::http_client_builder;

pub mod lyric_native;
