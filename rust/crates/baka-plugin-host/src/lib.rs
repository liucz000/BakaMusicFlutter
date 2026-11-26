//! QuickJS host for externally installed BakaMusic plugins.
//!
//! Each plugin has an isolated runtime and context. Compatibility modules
//! provide HTTP, text, crypto and DOM helpers; native tests use controlled
//! fixtures and local servers rather than provider availability gates.

mod call_scope;
mod host;
mod http_client;
mod lifecycle;
pub mod lx_network;
pub mod shim;
mod v2;
pub mod workspace_transport;

pub use host::{PluginHost, ScriptId};
pub use http_client::http_client_builder;

pub mod lyric_native;
