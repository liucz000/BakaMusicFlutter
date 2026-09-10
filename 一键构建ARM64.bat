@echo off
setlocal EnableExtensions

title BakaMusic - Build ARM64 APK
cd /d "%~dp0"

echo ========================================
echo   BakaMusic ARM64 APK Builder
echo ========================================
echo.

call "%~dp0scripts\build-arm64-v8a.bat" release
set "RESULT=%ERRORLEVEL%"

echo.
if "%RESULT%"=="0" (
  echo Build finished. The APK is in:
  echo %~dp0build\app\outputs\flutter-apk\app-arm64-v8a-release.apk
) else (
  echo Build failed with exit code %RESULT%.
)
echo.
pause
exit /b %RESULT%
