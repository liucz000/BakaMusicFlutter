[CmdletBinding()]
param(
    [ValidateRange(1, 100)] [int]$Attempts = 5,
    [ValidateRange(1, 120)] [int]$TimeoutSeconds = 20,
    [switch]$ServiceFirst
)

# Install a release APK built with --dart-define=BAKA_STARTUP_TRACE=true first.
# Uses the connected adb device without clearing settings, queues or music.
# This verifies bootstrap completion; inspect the actual page separately.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Invoke-Adb {
    param([Parameter(Mandatory)] [string[]]$Arguments)
    $output = & adb @Arguments
    if ($LASTEXITCODE -ne 0) { throw "adb $($Arguments[0]) failed ($LASTEXITCODE)" }
    return ($output -join "`n")
}

for ($attempt = 1; $attempt -le $Attempts; $attempt++) {
    $captureFile = New-TemporaryFile
    $captureErrors = New-TemporaryFile
    # Capture before starting either component: busy vendor log buffers may
    # evict a service-start failure before its Activity is opened two seconds later.
    $capture = Start-Process -FilePath (Get-Command adb).Source -ArgumentList @(
        'logcat', '-T', '1', '-v', 'threadtime', '-s', 'flutter', 'AndroidRuntime'
    ) -PassThru -WindowStyle Hidden -RedirectStandardOutput $captureFile.FullName `
        -RedirectStandardError $captureErrors.FullName
    try {
        $null = Invoke-Adb @('shell', 'am', 'force-stop', 'cc.baka.music')
        if ($ServiceFirst) {
            $null = Invoke-Adb @('shell', 'am', 'start-foreground-service', '-n',
                'cc.baka.music/com.ryanheise.audioservice.AudioService')
            # Let Dart subscribe/read preferences before Activity plugin attachment.
            Start-Sleep -Seconds 2
        }
        $null = Invoke-Adb @('shell', 'am', 'start', '-W', '-n', 'cc.baka.music/.MainActivity')
        $appProcess = (Invoke-Adb @('shell', 'pidof', 'cc.baka.music')).Trim()
        if ($appProcess -notmatch '^\d+$') { throw 'Expected one running app process' }
        $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
        $ready = $false
        do {
            $logs = ((Get-Content -LiteralPath $captureFile.FullName) | Where-Object {
                $_ -match "^\d{2}-\d{2}\s+\S+\s+$appProcess\s+"
            }) -join "`n"
            if ($logs -match '"phase":"bootstrapError"|Unhandled Exception') {
                throw "Cold start $attempt failed:`n$logs"
            }
            if ($logs -match 'MissingPluginException|FATAL EXCEPTION') {
                throw "Cold start $attempt has an unavailable native plugin:`n$logs"
            }
            $completion = $logs -split "`n" | Where-Object { $_ -match '"phase":"appFrameBuilt"' }
            if ($completion) {
                Write-Output "Cold start $attempt/$Attempts passed: $completion"
                $ready = $true
                break
            }
            Start-Sleep -Milliseconds 200
        } while ([DateTime]::UtcNow -lt $deadline)
        if (-not $ready) {
            throw "Cold start $attempt did not finish in ${TimeoutSeconds}s. Ensure BAKA_STARTUP_TRACE=true.`n$logs"
        }
    } finally {
        if (-not $capture.HasExited) { Stop-Process -Id $capture.Id }
        $null = $capture.WaitForExit(2000)
        $capture.Dispose()
        Remove-Item -LiteralPath $captureFile.FullName, $captureErrors.FullName
    }
}
