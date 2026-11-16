param(
  [string]$Ndk = 'D:/Android/SDK/ndk/29.0.14206865',
  [string]$RustToolchain = '1.100.0',
  [ValidateSet('aarch64-linux-android', 'x86_64-linux-android', 'armv7-linux-androideabi')]
  [string[]]$Targets = @('aarch64-linux-android')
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
  $env:CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER = $env:CC_aarch64_linux_android
  $env:CARGO_TARGET_X86_64_LINUX_ANDROID_LINKER = $env:CC_x86_64_linux_android
  $env:CC_armv7_linux_androideabi = "$tc/armv7a-linux-androideabi24-clang.cmd"
  $env:AR_armv7_linux_androideabi = "$tc/llvm-ar.exe"
  $env:CARGO_TARGET_ARMV7_LINUX_ANDROIDEABI_LINKER = $env:CC_armv7_linux_androideabi
  $targetArguments = @()
  foreach ($target in $Targets) { $targetArguments += @('--target', $target) }
  cargo "+$RustToolchain" build -p baka-ffi --release @targetArguments
  if ($LASTEXITCODE -ne 0) { throw 'Rust Android build failed' }
  $abis = @{ 'aarch64-linux-android' = 'arm64-v8a'; 'x86_64-linux-android' = 'x86_64'; 'armv7-linux-androideabi' = 'armeabi-v7a' }
  foreach ($target in $Targets) {
    $destination = "../android/app/src/main/jniLibs/$($abis[$target])"
    New-Item -ItemType Directory -Force -Path $destination | Out-Null
    Copy-Item -LiteralPath "target/$target/release/libbaka_ffi.so" -Destination "$destination/libbaka_ffi.so" -Force
  }
} finally { Pop-Location }
