# Git reference recovery

The 41-byte `.git/refs/heads/main` file contained only NUL bytes. Both HEAD and main reflogs ended at `1c3ae8c46a4f0c1b0a2e2a29ac7f75dc70243b70`; that commit object was readable. Before any recovery, `git write-tree` and the recovered commit tree both returned `990f3d595337895332eb815f1bf2cccdf0e9ff82`.

Backed up the corrupt reference, HEAD, index, and both reflogs under ignored `artifacts/git-repair-2026-11-28/`. Restored only the main ref to the proven commit. No reset, checkout, index replacement, garbage collection, or source changes were performed.

Validation: `git status --short` was empty after recovery; recent history was readable; `git fsck --full` exited 0, with only dangling blobs/trees and no missing or corrupt objects. Dangling objects were retained. Root cause of the zero-filled ref is unknown.

External Claude calls were skipped as required by the machine-wide override.

The first signed commit attempt could not reach the configured 1Password agent. After the user requested signed commits, signing succeeded and the archive was amended with a valid signature (git signature status G). Persistent signing configuration is unchanged.
