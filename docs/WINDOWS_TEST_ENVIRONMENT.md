# Windows 检查环境

## 构建缓存与临时盘空间（2026-10-20）

两项 document_tree 失败在 `rust/` 下执行
`cargo clean -p baka-local-library` 并重新编译后通过。行为与源码不符时，
先排除旧构建产物，再重建并复制根目录 DLL；不要降低断言来适配旧二进制。

系统 TEMP 盘空间不足可能导致 Dart 编译或大文件标签测试失败。可在仓库
根目录仅为当前 PowerShell 进程设置临时目录，不改系统设置：

```powershell
New-Item -ItemType Directory -Path artifacts/test-temp -Force | Out-Null
$env:TEMP = Join-Path (Get-Location) 'artifacts/test-temp'
$env:TMP = $env:TEMP
```

以下是排查步骤，不应把所有测试失败都归因于环境。

## Flutter 回环连接

若 flutter_tester 的 WebSocket 握手报错，检查代理是否转发了回环请求：

```powershell
$env:NO_PROXY = '127.0.0.1,localhost,::1'
flutter test
```

保留已有 PATH，若日志输出不完整可重定向到 gitignored 的 `artifacts/`。
`flutter analyze` 保持默认门槛；`analysis_options.yaml` 排除本地产物目录。

## Rust 宿主库

FFI 测试加载仓库根的 `baka_ffi.dll`。Rust 改动后先重建，避免测试到旧库：

```powershell
Push-Location rust
cargo build -p baka-ffi
if ($LASTEXITCODE -ne 0) { throw 'Rust build failed' }
Pop-Location
Copy-Item rust/target/debug/baka_ffi.dll baka_ffi.dll -Force
```

Android 构建不替代 Windows DLL。生产构建维持默认 Cargo features，
不启用已归档的 `native-lyric-renderer`。

链接器提示输出文件被占用时，先检查是否有上一轮测试进程仍在运行；
只结束确认属于该轮测试的进程。测试挂起本身仍需单独记录和调查。
磁盘不足时检查构建盘与 TEMP 所在盘空间，按需设置进程级 TEMP/TMP。
设备连接和 adb 状态依实际环境检查，不假定每次调用都会重置 daemon。

## 已复现的 FFI 并发测试挂起

2026-09-12：默认并行运行 `baka-ffi --lib` 时，
`concurrent_ffi_results_remain_isolated_across_threads` 留在运行中；
独立运行该测试通过，`--test-threads=1` 全套 61 项通过、1 项忽略。
这是待调查的并发/调度问题，勿归为代理故障或以串行通过宣称修复。
排查时给测试设置外部时限，超时后核对进程路径和启动时间再结束对应进程。
