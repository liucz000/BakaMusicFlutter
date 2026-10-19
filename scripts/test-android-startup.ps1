[CmdletBinding()]
param(
    [ValidateRange(1, 100)] [int]$Attempts = 5,
    [ValidateRange(1, 120)] [int]$TimeoutSeconds = 20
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
    $null = Invoke-Adb @('shell', 'am', 'force-stop', 'cc.baka.music')
    $null = Invoke-Adb @('shell', 'am', 'start', '-W', '-n', 'cc.baka.music/.MainActivity')
    $appProcess = (Invoke-Adb @('shell', 'pidof', 'cc.baka.music')).Trim()
    if ($appProcess -notmatch '^\d+$') { throw 'Expected one running app process' }
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    $ready = $false
    do {
        $logs = Invoke-Adb @('logcat', '-d', "--pid=$appProcess", '-s', 'flutter')
        if ($logs -match '"phase":"bootstrapError"|Unhandled Exception') {
            throw "Cold start $attempt failed:`n$logs"
        }
        $completion = $logs -split "`n" | Where-Object { $_ -match '"phase":"appRunApp"' }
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
}
