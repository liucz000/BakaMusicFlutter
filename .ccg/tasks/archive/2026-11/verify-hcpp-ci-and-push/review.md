# Local review

Current source and CI wiring are consistent with HCPP disabled. Both rendering
variants inherit the same explicit false metadata, and the release invocation
does not pass a CLI flag that overrides it. The shared SDK helper's defaulting
behavior was checked locally.

Material finding: the actual published v0.5.6+5006 packages still contain true.
They belong to the older successful CI source, not the subsequent policy fix.
The version-file trigger means this documentation-only push will not replace
them. The final response must distinguish current configuration from released
package behavior and must not claim a new CI build passed.

Checks passed: 31 mobile CI tests, PowerShell syntax, manifest and release-chain
audit, published package checksums/ABI/CRC/metadata, and diff whitespace checks.
Reviewed push contents contain completed documentation/task records. Private
archives, temporary downloads and device logs are excluded. No external Claude
review ran.
