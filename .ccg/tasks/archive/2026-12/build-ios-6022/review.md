# Build dispatch

Source 16afe28bf9e6523866b12c2fffc3ed93f83eb5e3, version 0.6.2+6022, pushed.
Dedicated iOS workflow run 47363672040 has one Device Release job. Automatic
cross-platform dispatch was suppressed; no Android build was requested.

User clarified AC-4 and E-AC-3 already work. AV3A is the only reported decoder
fault. Regression coverage and Pro policy changes must not be described as
repairs to already-working codecs. AV3A original-source repair remains unproven.

Build completed successfully. Apple Rust slices, unsigned device Release, package
and upload passed. Downloaded IPA, checksum and receipt locally at user request.
Independent SHA-256 matches release asset digest and checksum; ZIP CRC passes;
embedded Info.plist version/build is 0.6.2/6022. Receipt source SHA and run match.
IPA bytes: 24,030,940. SHA-256:
4ddfffc99e67cc5044a60a134d5415dcbacfd5894e7b929546eb88347d2fd37a.
This verifies build/package/download integrity, not AV3A device playback.
