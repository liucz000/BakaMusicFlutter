param(
  [string]$Ndk = 'D:/Android/SDK/ndk/29.0.14206865',
  [string]$RustToolchain = '1.99.0'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$tc = Join-Path $Ndk 'toolchains/llvm/prebuilt/windows-x86_64/bin'
if (!(Test-Path -LiteralPath "$tc/llvm-ar.exe")) { throw "NDK toolchain missing: $tc" }
Push-Location (Join-Path $root 'rust')
try {
  $env:CC_aarch64_linux_android = "$tc/aarch64-linux-android24-clang.cmd"
  $env:AR_aarch64_linux_android = "$tc/llvm-ar.exe"
  $env:CC_x86_64_linux_android = "$tc/x86_64-linux-android24-clang.cmd"
  $env:AR_x86_64_linux_android = "$tc/llvm-ar.exe"
  cargo "+$RustToolchain" build -p baka-ffi --release --target aarch64-linux-android --target x86_64-linux-android
  if ($LASTEXITCODE -ne 0) { throw 'Rust Android build failed' }
  Copy-Item -LiteralPath 'target/aarch64-linux-android/release/libbaka_ffi.so' -Destination '../android/app/src/main/jniLibs/arm64-v8a/libbaka_ffi.so' -Force
  Copy-Item -LiteralPath 'target/x86_64-linux-android/release/libbaka_ffi.so' -Destination '../android/app/src/main/jniLibs/x86_64/libbaka_ffi.so' -Force
} finally { Pop-Location }
