# Residual files staged for manual deletion

At the user's request, all residuals listed by the preceding cleanup task were
moved into dedicated folders. The moves stay on their original volumes; this
task does not claim additional space recovery or delete any files.

| Folder | Contents | Payload bytes |
| --- | --- | ---: |
| C:/HCPP-DELETE-ME-20261129 | Nine former temporary diagnostic directories | 380,657,176 (363 MiB) |
| D:/HCPP-DELETE-ME-20261129 | Engine artifacts, uncompressed archive copy, Ninja metadata, Python engine cache | 488,473,658 (465.8 MiB) |
| /home/zako/HCPP-DELETE-ME-20261129 in Ubuntu | Remaining tracked experiment checkout | 240,676,864 allocated (229.5 MiB) |

The Ubuntu folder is available from Windows Explorer at
\\wsl.localhost\Ubuntu\home\zako\HCPP-DELETE-ME-20261129.
Each staging root contains a deletion note; the D: folder also contains the
Chinese master list with all three locations. The user can delete the three
staging roots in their entirety.

Validation: all 13 Windows source directories are absent from their old paths;
all 2,208 files were checked by size and SHA256 before and after their moves.
The Ubuntu directory retained its inode and allocated-byte count after the
same-filesystem rename; its old path is absent. Symbolic links were preserved
without traversing their targets. The Windows Explorer UNC path was checked.

The verified engine ZIP stays at
D:/Backups/BakaMusicFlutter/hcpp-engine-20261129.zip with unchanged SHA256
5f882d4afc26a8188a57719f05d6ea2902461997fa3d50cedcfbfd050acda643.
The official arm64 HCPP-off APK remains in its original artifact folder with
unchanged SHA256 4fd7b4a58cecf4b7c8fb4346ab9b2952d53abcbbb260c909b513aa46b5b04f30.
The shared Flutter SDK and unrelated WSL environments were not staging targets.

No application code changed. Relevant checks are filesystem move/integrity
verification and git diff --check; no app test rebuild was required.
