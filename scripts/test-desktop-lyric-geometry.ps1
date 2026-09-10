$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$class = Get-ChildItem (Join-Path $root 'build/app') -Recurse -Filter 'DesktopLyricGeometry.class' |
  Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (!$class) { throw 'Build the Android APK first to compile DesktopLyricGeometry.' }
$classes = $class.Directory.Parent.Parent.Parent.FullName
$gradleHome = if ($env:GRADLE_USER_HOME) { $env:GRADLE_USER_HOME } else { Join-Path $env:USERPROFILE '.gradle' }
$stdlib = Get-ChildItem (Join-Path $gradleHome 'caches/modules-2/files-2.1/org.jetbrains.kotlin/kotlin-stdlib/2.*') -Recurse -Filter 'kotlin-stdlib-*.jar' |
  Sort-Object FullName -Descending | Select-Object -First 1
if (!$stdlib) { throw 'Kotlin 2.x stdlib not found in the Gradle cache.' }
$output = Join-Path $root 'build/desktop-lyric-geometry'
New-Item -ItemType Directory -Path $output -Force | Out-Null
$classpath = "$classes;$($stdlib.FullName)"
& javac -encoding UTF-8 -cp $classpath -d $output (Join-Path $root 'test/native/DesktopLyricGeometryCheck.java')
if ($LASTEXITCODE -ne 0) { throw 'Geometry check compilation failed.' }
& java -cp "$output;$classpath" DesktopLyricGeometryCheck
if ($LASTEXITCODE -ne 0) { throw 'Geometry checks failed.' }
