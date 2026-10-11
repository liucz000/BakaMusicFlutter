[CmdletBinding()]
param(
    [string]$ProjectRoot,
    [string]$FlutterSdk
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

try {
    if (-not $ProjectRoot) { $ProjectRoot = Split-Path -Parent $PSScriptRoot }
    if (-not $FlutterSdk) { $FlutterSdk = $env:BAKA_FLUTTER_SDK }
    if (-not $FlutterSdk) {
        $properties = Join-Path $ProjectRoot 'android/local.properties'
        if (Test-Path -LiteralPath $properties -PathType Leaf) {
            foreach ($line in Get-Content -LiteralPath $properties) {
                if ($line -match '^\s*flutter\.sdk\s*=(.*)$') {
                    $FlutterSdk = $Matches[1].Trim().Replace('\:', ':').Replace('\\', '\')
                    break
                }
            }
        }
    }
    if ($FlutterSdk) {
        $suffix = if ($env:OS -eq 'Windows_NT') { '.bat' } else { '' }
        $flutterCommand = Join-Path $FlutterSdk "bin/flutter$suffix"
        if (-not (Test-Path -LiteralPath $flutterCommand -PathType Leaf)) {
            throw "Flutter SDK not found at $FlutterSdk. Set BAKA_FLUTTER_SDK or update android/local.properties."
        }
        $flutterCommand = (Resolve-Path -LiteralPath $flutterCommand).Path
    } else {
        $flutterCommand = (Get-Command flutter -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    }

    $pubspec = Get-Content -LiteralPath (Join-Path $ProjectRoot 'pubspec.yaml') -Raw
    if ($pubspec -notmatch '(?m)^\s+sdk:\s*\^(\d+\.\d+\.\d+)\s*$') {
        throw 'Expected a caret Dart SDK constraint in pubspec.yaml.'
    }
    $minimumDart = [version]$Matches[1]
    if ($pubspec -notmatch '(?m)^\s+flutter:\s*[''"]?>=(\d+\.\d+\.\d+)[''"]?\s*$') {
        throw 'Expected a minimum Flutter SDK constraint in pubspec.yaml.'
    }
    $minimumFlutter = [version]$Matches[1]
    $versionOutput = & $flutterCommand --version --machine
    if ($LASTEXITCODE -ne 0) { throw 'Unable to read Flutter SDK version.' }
    $sdk = ($versionOutput -join "`n") | ConvertFrom-Json
    if ($sdk.frameworkVersion -notmatch '^\d+\.\d+\.\d+$' -or $sdk.dartSdkVersion -notmatch '^\d+\.\d+\.\d+$') {
        throw 'Use a stable Flutter SDK, not a prerelease SDK.'
    }
    $actualFlutter = [version]$sdk.frameworkVersion
    $actualDart = [version]$sdk.dartSdkVersion
    if ($actualFlutter -lt $minimumFlutter -or $actualDart -lt $minimumDart -or $actualDart.Major -ne $minimumDart.Major) {
        throw "Selected Flutter $actualFlutter / Dart $actualDart at $flutterCommand; required Flutter >= $minimumFlutter / Dart ^$minimumDart. Set BAKA_FLUTTER_SDK to a compatible SDK or update android/local.properties."
    }
    Write-Output $flutterCommand
} catch {
    [Console]::Error.WriteLine("[ERROR] $($_.Exception.Message)")
    exit 1
}
