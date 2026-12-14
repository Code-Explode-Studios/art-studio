@echo off
setlocal EnableExtensions
cd /d "%~dp0.."
set "BUILD_MODE=%~1"
if /I not "%BUILD_MODE%"=="Fast" if /I not "%BUILD_MODE%"=="Full" exit /b 2
title Art Studio - %BUILD_MODE% Build
set "VSDEVCMD="
for %%Y in (2022 2026 2019) do (
  for %%E in (BuildTools Community Professional Enterprise) do (
    if not defined VSDEVCMD if exist "%ProgramFiles(x86)%\Microsoft Visual Studio\%%Y\%%E\Common7\Tools\VsDevCmd.bat" set "VSDEVCMD=%ProgramFiles(x86)%\Microsoft Visual Studio\%%Y\%%E\Common7\Tools\VsDevCmd.bat"
    if not defined VSDEVCMD if exist "%ProgramFiles%\Microsoft Visual Studio\%%Y\%%E\Common7\Tools\VsDevCmd.bat" set "VSDEVCMD=%ProgramFiles%\Microsoft Visual Studio\%%Y\%%E\Common7\Tools\VsDevCmd.bat"
  )
)
if not defined VSDEVCMD goto :missing_vs
call "%VSDEVCMD%" -no_logo -arch=x64 -host_arch=x64
if errorlevel 1 goto :missing_vs
where link.exe >nul 2>nul
if errorlevel 1 goto :missing_vs
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0build-local-windows.ps1" -Mode "%BUILD_MODE%"
set "BUILD_EXIT=%ERRORLEVEL%"
echo.
pause
exit /b %BUILD_EXIT%
:missing_vs
echo [ERROR] Could not initialize Visual Studio x64 C++ Build Tools.
echo Install or repair Desktop development with C++ and the Windows SDK.
pause
exit /b 1
