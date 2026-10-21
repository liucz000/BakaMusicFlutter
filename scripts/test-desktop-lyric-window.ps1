param([string]$Serial)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$class = Get-ChildItem (Join-Path $root 'build/app') -Recurse -Filter 'DesktopLyricWindow.class' |
  Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (!$class) { throw 'Run android/gradlew.bat :app:compileDebugKotlin first.' }
$sdk = $env:ANDROID_HOME
if (!$sdk) { throw 'ANDROID_HOME must point to the Android SDK.' }
$platform = Get-ChildItem (Join-Path $sdk 'platforms') -Directory |
  Where-Object Name -Match '^android-\d+(\.\d+)?$' |
  Sort-Object { [version](($_.Name -replace '^android-', '') + '.0') } -Descending | Select-Object -First 1
$buildTools = Get-ChildItem (Join-Path $sdk 'build-tools') -Directory |
  Where-Object Name -Match '^\d+\.\d+\.\d+$' |
  Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
if (!$platform -or !$buildTools) { throw 'Android SDK platforms and build-tools are required.' }
$androidJar = Join-Path $platform.FullName 'android.jar'
$d8 = Join-Path $buildTools.FullName 'd8.bat'
$adb = Join-Path $sdk 'platform-tools/adb.exe'
$gradleHome = if ($env:GRADLE_USER_HOME) { $env:GRADLE_USER_HOME } else { Join-Path $env:USERPROFILE '.gradle' }
$stdlib = Get-ChildItem (Join-Path $gradleHome 'caches/modules-2/files-2.1/org.jetbrains.kotlin/kotlin-stdlib/2.*') -Recurse -Filter 'kotlin-stdlib-*.jar' |
  Sort-Object FullName -Descending | Select-Object -First 1
if (!$stdlib) { throw 'Kotlin 2.x stdlib not found in the Gradle cache.' }
$output = Join-Path $root 'build/desktop-lyric-window'
$package = Join-Path $output 'cc/baka/music'
New-Item -ItemType Directory -Path $package -Force | Out-Null
Copy-Item -LiteralPath $class.FullName -Destination (Join-Path $package $class.Name)
& javac --release 17 -encoding UTF-8 -cp "$output;$androidJar;$($stdlib.FullName)" -d $output (Join-Path $root 'test/native/DesktopLyricWindowCheck.java')
if ($LASTEXITCODE -ne 0) { throw 'Window check compilation failed.' }
$inputJar = Join-Path $output 'input.jar'
$dexJar = Join-Path $output 'check.zip'
& jar --create --file $inputJar -C $output cc
if ($LASTEXITCODE -ne 0) { throw 'Window check packaging failed.' }
$dexLog = Join-Path $output 'd8.log'
& $d8 --debug --min-api 24 --lib $androidJar --output $dexJar $inputJar $stdlib.FullName *> $dexLog
if ($LASTEXITCODE -ne 0) {
  Get-Content $dexLog -Tail 40
  throw "Window check dex compilation failed. Full output: $dexLog"
}
$deviceArgs = if ($Serial) { @('-s', $Serial) } else { @() }
$remote = '/data/local/tmp/baka-desktop-lyric-window-check.jar'
& $adb @deviceArgs push $dexJar $remote
if ($LASTEXITCODE -ne 0) { throw 'Window check upload failed.' }
try {
  & $adb @deviceArgs shell "CLASSPATH=$remote app_process / cc.baka.music.DesktopLyricWindowCheck"
  if ($LASTEXITCODE -ne 0) { throw 'Device window layout checks failed.' }
} finally {
  & $adb @deviceArgs shell rm $remote
}
