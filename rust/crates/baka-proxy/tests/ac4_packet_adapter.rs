// Exercise the production Android packet adapter without linking the entire
// application's exported C ABI into a host test binary.
#[path = "../../baka-ffi/src/ac4_decoder.rs"]
mod ac4_packet_adapter;
