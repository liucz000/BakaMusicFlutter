// Exercise the actual Android adapter against the shared packet implementation
// without linking the application's unrelated exported C ABI into host tests.
#[allow(dead_code)]
#[path = "../../baka-ffi/src/av3a_decoder.rs"]
mod av3a_packet_adapter;
