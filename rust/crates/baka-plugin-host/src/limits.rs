//! Shared byte capacities for plugin admission and native SDK services.
//! All sizes use binary MiB; storage counts UTF-8 key and value bytes together.
pub const PLUGIN_SOURCE_BYTES: usize = 10 * 1024 * 1024;
pub const HTTP_RESPONSE_BYTES: usize = 32 * 1024 * 1024;
pub const STORAGE_BYTES: usize = 20 * 1024 * 1024;
pub const BYTE_OPERATION_BYTES: usize = 32 * 1024 * 1024;
pub const HEAP_BYTES: usize = 256 * 1024 * 1024;
