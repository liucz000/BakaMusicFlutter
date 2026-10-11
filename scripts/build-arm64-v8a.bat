@echo off
setlocal EnableExtensions EnableDelayedExpansion

rem Usage:
rem   scripts\build-arm64-v8a.bat [release^|debug^|profile] [NDK_PATH]
rem Defaults to release. The second argument overrides NDK auto-detection.

set "BUILD_MODE=%~1"
if not defined BUILD_MODE set "BUILD_MODE=release"

if /I "%BUILD_MODE%"=="release" goto :mode_ok
if /I "%BUILD_MODE%"=="debug" goto :mode_ok
if /I "%BUILD_MODE%"=="profile" goto :mode_ok
echo [ERROR] Invalid mode: %BUILD_MODE%
echo Usage: %~nx0 [release^|debug^|profile] [NDK_PATH]
exit /b 2

:mode_ok
for %%I in ("%~dp0..") do set "PROJECT_ROOT=%%~fI"

set "NDK_PATH=%~2"
if not defined NDK_PATH if defined ANDROID_NDK_HOME set "NDK_PATH=%ANDROID_NDK_HOME%"
if not defined NDK_PATH if defined ANDROID_NDK_ROOT set "NDK_PATH=%ANDROID_NDK_ROOT%"

if not defined NDK_PATH if defined ANDROID_HOME (
  for /f "delims=" %%D in ('dir /b /ad /o-n "%ANDROID_HOME%\ndk" 2^>nul') do if not defined NDK_PATH set "NDK_PATH=%ANDROID_HOME%\ndk\%%D"
)

if not defined NDK_PATH set "NDK_PATH=D:\Android\SDK\ndk\29.0.14206865"
set "NDK_TOOLCHAIN=%NDK_PATH%\toolchains\llvm\prebuilt\windows-x86_64\bin"

if not exist "%NDK_TOOLCHAIN%\llvm-ar.exe" (
  echo [ERROR] Android NDK toolchain was not found:
  echo         %NDK_TOOLCHAIN%
  echo Pass the NDK root as the second argument or set ANDROID_NDK_HOME.
  exit /b 3
)

set "FLUTTER_RESOLUTION=%TEMP%\baka-flutter-%RANDOM%-%RANDOM%.txt"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0resolve-flutter.ps1" -ProjectRoot "%PROJECT_ROOT%" > "%FLUTTER_RESOLUTION%"
if errorlevel 1 (
  del /q "%FLUTTER_RESOLUTION%" >nul 2>nul
  exit /b 4
)
set /p "FLUTTER_COMMAND=" < "%FLUTTER_RESOLUTION%"
del /q "%FLUTTER_RESOLUTION%" >nul 2>nul
echo [SDK] %FLUTTER_COMMAND%

where cargo >nul 2>nul
if errorlevel 1 (
  echo [ERROR] cargo was not found in PATH.
  exit /b 5
)

echo [1/3] Building Rust FFI for arm64-v8a...
set "CC_aarch64_linux_android=%NDK_TOOLCHAIN%\aarch64-linux-android24-clang.cmd"
set "AR_aarch64_linux_android=%NDK_TOOLCHAIN%\llvm-ar.exe"
set "ANDROID_NDK_HOME=%NDK_PATH%"

pushd "%PROJECT_ROOT%\rust"
cargo build -p baka-ffi --release --target aarch64-linux-android
if errorlevel 1 (
  set "RESULT=!ERRORLEVEL!"
  popd
  echo [ERROR] Rust ARM64 build failed.
  exit /b !RESULT!
)
popd

echo [2/3] Copying libbaka_ffi.so into Android jniLibs...
if not exist "%PROJECT_ROOT%\android\app\src\main\jniLibs\arm64-v8a" mkdir "%PROJECT_ROOT%\android\app\src\main\jniLibs\arm64-v8a"
copy /y "%PROJECT_ROOT%\rust\target\aarch64-linux-android\release\libbaka_ffi.so" "%PROJECT_ROOT%\android\app\src\main\jniLibs\arm64-v8a\libbaka_ffi.so" >nul
if errorlevel 1 (
  echo [ERROR] Failed to copy libbaka_ffi.so.
  exit /b 6
)

echo [3/3] Building Flutter %BUILD_MODE% APK for arm64-v8a...
pushd "%PROJECT_ROOT%"
call "%FLUTTER_COMMAND%" build apk --%BUILD_MODE% --target-platform android-arm64 --split-per-abi
if errorlevel 1 (
  set "RESULT=!ERRORLEVEL!"
  popd
  echo [ERROR] Flutter APK build failed.
  exit /b !RESULT!
)
popd

set "APK_PATH=%PROJECT_ROOT%\build\app\outputs\flutter-apk\app-arm64-v8a-%BUILD_MODE%.apk"
if not exist "%APK_PATH%" (
  echo [ERROR] Expected ARM64 APK was not produced:
  echo         %APK_PATH%
  exit /b 7
)
echo.
echo [OK] ARM64 APK built successfully:
echo      %APK_PATH%
exit /b 0
