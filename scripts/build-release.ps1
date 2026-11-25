[CmdletBinding()]
param(
    [string]$Ndk,
    [string]$FlutterSdk,
    [switch]$Clean,
    [switch]$SkipChecks,
    [switch]$UseCachedRustLibraries,
    [switch]$IncludeTextureCompatibility,
    [switch]$DisableDartObfuscation,
    [switch]$AllowUnsigned
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$ProjectRoot = Split-Path -Parent $PSScriptRoot
$AndroidRoot = Join-Path $ProjectRoot 'android'
$RustRoot = Join-Path $ProjectRoot 'rust'
$LocalPropertiesPath = Join-Path $AndroidRoot 'local.properties'
$KeyPropertiesPath = Join-Path $AndroidRoot 'key.properties'
$FlutterCommand = & (Join-Path $PSScriptRoot 'resolve-flutter.ps1') -ProjectRoot $ProjectRoot -FlutterSdk $FlutterSdk
if (-not $FlutterCommand) { throw 'Flutter SDK validation failed.' }

function Invoke-Checked {
    param(
        [Parameter(Mandatory)] [string]$Program,
        [Parameter(Mandatory)] [string[]]$Arguments,
        [Parameter(Mandatory)] [string]$WorkingDirectory
    )

    Push-Location $WorkingDirectory
    $commandTimer = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        Write-Host ("> {0} {1}" -f $Program, ($Arguments -join ' ')) -ForegroundColor DarkGray
        & $Program @Arguments
        if ($LASTEXITCODE -ne 0) {
            throw "$Program exited with code $LASTEXITCODE"
        }
    } finally {
        $commandTimer.Stop()
        Write-Host ("{0} elapsed: {1:N1}s" -f $Program, $commandTimer.Elapsed.TotalSeconds)
        Pop-Location
    }
}

function Read-JavaProperties {
    param([Parameter(Mandatory)] [string]$Path)
    $properties = @{}
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $properties }

    foreach ($line in Get-Content -LiteralPath $Path) {
        $trimmed = $line.Trim()
        if (-not $trimmed -or $trimmed.StartsWith('#') -or -not $trimmed.Contains('=')) { continue }
        $pair = $trimmed.Split('=', 2)
        $properties[$pair[0].Trim()] = $pair[1].Trim().Replace('\:', ':').Replace('\\', '\')
    }
    return $properties
}

function Resolve-NdkPath {
    if ($Ndk) { return (Resolve-Path -LiteralPath $Ndk).Path }
    if ($env:ANDROID_NDK_HOME) { return (Resolve-Path -LiteralPath $env:ANDROID_NDK_HOME).Path }
    if ($env:ANDROID_NDK_ROOT) { return (Resolve-Path -LiteralPath $env:ANDROID_NDK_ROOT).Path }

    $local = Read-JavaProperties $LocalPropertiesPath
    $sdk = if ($local.ContainsKey('sdk.dir')) { $local['sdk.dir'] } elseif ($env:ANDROID_HOME) { $env:ANDROID_HOME } else { $null }
    if (-not $sdk) { throw 'Set ANDROID_HOME or pass -Ndk.' }

    $selectedFlutterSdk = Split-Path -Parent (Split-Path -Parent $FlutterCommand)
    if ($selectedFlutterSdk) {
        $extension = Join-Path $selectedFlutterSdk 'packages/flutter_tools/gradle/src/main/kotlin/FlutterExtension.kt'
        if (Test-Path -LiteralPath $extension) {
            $match = Select-String -LiteralPath $extension -Pattern 'val ndkVersion(?:\s*:\s*\w+)?\s*=\s*"([^"]+)"' | Select-Object -First 1
            if ($match) {
                $candidate = Join-Path $sdk "ndk/$($match.Matches[0].Groups[1].Value)"
                if (Test-Path -LiteralPath $candidate -PathType Container) { return (Resolve-Path -LiteralPath $candidate).Path }
            }
        }
    }

    $installed = Get-ChildItem -LiteralPath (Join-Path $sdk 'ndk') -Directory |
        Where-Object { $_.Name -match '^\d+(\.\d+)+$' } |
        Sort-Object { [version]$_.Name } -Descending |
        Select-Object -First 1
    if (-not $installed) { throw "No Android NDK installation was found under $sdk\ndk." }
    return $installed.FullName
}

function Test-ReleaseSigningConfigured {
    $keys = Read-JavaProperties $KeyPropertiesPath
    $requiredKeys = @('storeFile', 'storePassword', 'keyAlias', 'keyPassword')
    $missingFileKeys = @($requiredKeys | Where-Object {
        -not $keys.ContainsKey($_) -or [string]::IsNullOrWhiteSpace($keys[$_])
    })
    if ($keys.Count -gt 0 -and $missingFileKeys.Count -eq 0) { return $true }

    $environmentValues = @(
        $env:BAKA_ANDROID_STORE_FILE,
        $env:BAKA_ANDROID_STORE_PASSWORD,
        $env:BAKA_ANDROID_KEY_ALIAS,
        $env:BAKA_ANDROID_KEY_PASSWORD
    )
    return @($environmentValues | Where-Object { [string]::IsNullOrWhiteSpace($_) }).Count -eq 0
}

$signed = Test-ReleaseSigningConfigured
if (-not $signed -and -not $AllowUnsigned) {
    throw 'Release signing is not configured. Copy android/key.properties.example to android/key.properties, set BAKA_ANDROID_* variables, or use -AllowUnsigned for local package inspection.'
}

$ndkRoot = Resolve-NdkPath
$hostTag = if ($IsWindows) { 'windows-x86_64' } elseif ($IsLinux) { 'linux-x86_64' } else { 'darwin-x86_64' }
$toolchain = Join-Path $ndkRoot "toolchains/llvm/prebuilt/$hostTag/bin"
$commandSuffix = if ($IsWindows) { '.cmd' } else { '' }
$exeSuffix = if ($IsWindows) { '.exe' } else { '' }
$archiver = Join-Path $toolchain "llvm-ar$exeSuffix"
if (-not (Test-Path -LiteralPath $archiver -PathType Leaf)) { throw "NDK toolchain missing: $toolchain" }

$versionLine = Select-String -LiteralPath (Join-Path $ProjectRoot 'pubspec.yaml') -Pattern '^version:\s*(\S+)' | Select-Object -First 1
$version = if ($versionLine) { $versionLine.Matches[0].Groups[1].Value } else { 'unknown' }
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$releaseRoot = Join-Path $ProjectRoot "artifacts/release/$version-$stamp"
New-Item -ItemType Directory -Path $releaseRoot -Force | Out-Null

if ($Clean) {
    Invoke-Checked $FlutterCommand @('clean') $ProjectRoot
    Invoke-Checked 'cargo' @('clean') $RustRoot
}

Invoke-Checked $FlutterCommand @('pub', 'get', '--enforce-lockfile') $ProjectRoot

if (-not $SkipChecks) {
    Invoke-Checked $FlutterCommand @('analyze') $ProjectRoot
    Invoke-Checked $FlutterCommand @('test') $ProjectRoot
    Invoke-Checked 'cargo' @('test', '--workspace', '--locked') $RustRoot
}

$api = 24
$env:ANDROID_NDK_HOME = $ndkRoot
$env:CC_aarch64_linux_android = Join-Path $toolchain "aarch64-linux-android$api-clang$commandSuffix"
$env:AR_aarch64_linux_android = $archiver
$env:CC_armv7_linux_androideabi = Join-Path $toolchain "armv7a-linux-androideabi$api-clang$commandSuffix"
$env:AR_armv7_linux_androideabi = $archiver
$env:CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER = $env:CC_aarch64_linux_android
$env:CARGO_TARGET_ARMV7_LINUX_ANDROIDEABI_LINKER = $env:CC_armv7_linux_androideabi

$reuseNative = $false
if ($UseCachedRustLibraries -and -not $Clean) {
    # Never trust presence alone: bind both ABIs to current sources, the actual
    # NDK/Rust/clang identity and the checksums recorded before cache upload.
    if (-not $env:BAKA_ANDROID_NATIVE_TOOLCHAIN) {
        throw 'Cached native reuse requires BAKA_ANDROID_NATIVE_TOOLCHAIN from CI.'
    }
    & python (Join-Path $PSScriptRoot 'ci_mobile.py') android-native-cache verify --toolchain $env:BAKA_ANDROID_NATIVE_TOOLCHAIN
    $reuseNative = $LASTEXITCODE -eq 0
    if (-not $reuseNative) { Write-Warning 'Native cache verification failed; rebuilding both Rust libraries.' }
}

if (-not $reuseNative) {
    Invoke-Checked 'cargo' @(
        'build', '-p', 'baka-ffi', '--release', '--locked',
        '--timings',
        '--target', 'aarch64-linux-android',
        '--target', 'armv7-linux-androideabi'
    ) $RustRoot

    $jniRoot = Join-Path $AndroidRoot 'app/src/main/jniLibs'
    foreach ($native in @(
        @{ Target = 'aarch64-linux-android'; Abi = 'arm64-v8a' },
        @{ Target = 'armv7-linux-androideabi'; Abi = 'armeabi-v7a' }
    )) {
        $source = Join-Path $RustRoot "target/$($native.Target)/release/libbaka_ffi.so"
        $destinationDirectory = Join-Path $jniRoot $native.Abi
        New-Item -ItemType Directory -Path $destinationDirectory -Force | Out-Null
        Copy-Item -LiteralPath $source -Destination (Join-Path $destinationDirectory 'libbaka_ffi.so') -Force
    }
} else {
    Write-Host 'Reusing source- and toolchain-verified Rust libraries for both Android ABIs.'
}

$commonFlutterArguments = @(
    '--release', '--no-pub',
    '--tree-shake-icons'
)

$packageDirectory = Join-Path $releaseRoot 'packages'
New-Item -ItemType Directory -Path $packageDirectory -Force | Out-Null

$variants = @(
    @{ Mode = 'surface'; Platforms = 'android-arm,android-arm64'; Abis = @('arm64-v8a', 'armeabi-v7a'); Suffix = '' }
)
if ($IncludeTextureCompatibility) {
    $variants += @{ Mode = 'texture'; Platforms = 'android-arm64'; Abis = @('arm64-v8a'); Suffix = '-texture' }
}

$previousRenderMode = $env:ORG_GRADLE_PROJECT_bakaMainRenderMode
try {
    foreach ($variant in $variants) {
        $env:ORG_GRADLE_PROJECT_bakaMainRenderMode = $variant.Mode
        $dartSymbols = Join-Path $releaseRoot "dart-symbols/$($variant.Mode)"
        $metadataDirectory = Join-Path $releaseRoot "symbols/$($variant.Mode)"
        New-Item -ItemType Directory -Path $dartSymbols, $metadataDirectory -Force | Out-Null
        $flutterArguments = $commonFlutterArguments + @('--target-platform', $variant.Platforms)
        if (-not $DisableDartObfuscation) {
            $flutterArguments += @('--obfuscate', '--split-debug-info', $dartSymbols)
        }
        Invoke-Checked $FlutterCommand (@('build', 'apk', '--split-per-abi') + $flutterArguments) $ProjectRoot

        foreach ($abi in $variant.Abis) {
            $source = Join-Path $ProjectRoot "build/app/outputs/flutter-apk/app-$abi-release.apk"
            if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw "Missing release APK: $source" }
            $archive = [System.IO.Compression.ZipFile]::OpenRead($source)
            try {
                $packagedAbis = @($archive.Entries.FullName | ForEach-Object {
                    if ($_ -match '^lib/([^/]+)/[^/]+\.so$') { $Matches[1] }
                } | Sort-Object -Unique)
                if ($packagedAbis.Count -ne 1 -or $packagedAbis[0] -ne $abi) {
                    throw "Unexpected native ABIs in ${source}: $($packagedAbis -join ', ') (expected $abi)"
                }
            } finally {
                $archive.Dispose()
            }
            Copy-Item -LiteralPath $source -Destination (Join-Path $packageDirectory "BakaMusic-$version-$abi$($variant.Suffix)-release.apk") -Force
        }

        # Archive each build's symbols before the next variant overwrites them.
        foreach ($symbolSource in @(
            @{ Source = 'build/app/outputs/mapping/release'; Destination = 'r8' },
            @{ Source = 'build/app/outputs/native-debug-symbols/release'; Destination = 'android-native' }
        )) {
            $fullSource = Join-Path $ProjectRoot $symbolSource.Source
            if (Test-Path -LiteralPath $fullSource) {
                Copy-Item -LiteralPath $fullSource -Destination (Join-Path $metadataDirectory $symbolSource.Destination) -Recurse -Force
            }
        }
    }
} finally {
    $env:ORG_GRADLE_PROJECT_bakaMainRenderMode = $previousRenderMode
}

$packages = Get-ChildItem -LiteralPath $packageDirectory -File
if ($packages.Count -eq 0) { throw 'The build completed without producing a release package.' }
$checksums = foreach ($package in $packages) {
    $hash = Get-FileHash -LiteralPath $package.FullName -Algorithm SHA256
    "$($hash.Hash.ToLowerInvariant())  $($package.Name)"
}
$checksums | Set-Content -LiteralPath (Join-Path $packageDirectory 'SHA256SUMS') -Encoding utf8NoBOM

$gitRevision = (& git -C $ProjectRoot rev-parse --short HEAD 2>$null)
if ($LASTEXITCODE -ne 0) { $gitRevision = 'uncommitted' }
[ordered]@{
    version = $version
    revision = $gitRevision
    createdUtc = (Get-Date).ToUniversalTime().ToString('o')
    signed = $signed
    dartObfuscated = -not $DisableDartObfuscation
    r8Minified = $true
    resourcesShrunk = $true
    apkCompression = 'deflate-9-except-resource-table-and-art-profiles'
    ndk = $ndkRoot
    abis = @('arm64-v8a', 'armeabi-v7a')
    renderVariants = @($variants | ForEach-Object { [ordered]@{ mode = $_.Mode; abis = $_.Abis } })
    packages = @($packages.Name)
} | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $releaseRoot 'build-manifest.json') -Encoding utf8NoBOM

Write-Host "Release output: $releaseRoot" -ForegroundColor Green
