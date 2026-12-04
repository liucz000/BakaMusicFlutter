# baka-original-io

Scoped original-file access for BakaMusic.

`with_read(path, operation)` runs the complete operation inside a synchronous
Foundation `NSFileCoordinator` read accessor on iOS. Other targets preserve the
ordinary filesystem operation. It does not copy audio, parse formats, grant
permission, or create an application media cache. Native iOS directory URLs stay in Rust;
security scopes open only while a scanner, reader or installed player owns them.

```rust
let length = baka_original_io::with_read(path, |actual| {
    Ok(std::fs::metadata(actual)?.len())
})?;
```

Call from a blocking/native worker. Pending provider coordination times out after
30 seconds. `with_read_cancellable` also accepts a thread-safe abandonment check
for cancelled HTTP consumers. Executing I/O must observe its own cancellation. File handles must be consumed and closed
inside the operation; returning a handle for later reads does not retain the
coordinated accessor. Same-path nested reads reuse the existing accessor.
Provider failures remain I/O failures; redirected paths are rejected until an
explicit source migration has reconciled identity.

`with_delete(path, operation)` uses the iOS coordinator's `ForDeleting` write
accessor. The caller must validate the authorized root and recheck the expected
file identity and observation inside that accessor before deleting. Other
targets retain the same scoped filesystem operation. Do not start a nested read
coordinator inside the deletion accessor.

Host tests verify the transparent operation/error contract. The deletion
accessor still requires Apple compilation and real provider/device verification.

Directory grants are registered by the native Files bridge with a borrowed NSURL,
never bookmark bytes in Dart. `scope::Ticket` retains a capability without opening
it; `Ticket::acquire` creates a shared `ScopeLease`. The last consumer closes the
OS scope immediately. Up to 256 saved registrations and 32 active scopes are
supported; the Swift probe balances its own short-lived access separately.
Installed playback holds its lease across pause/stop; source replacement releases
it while already-running Range workers finish with their own leases.
