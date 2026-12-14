@echo off
rem Refresh dependencies, run tests, build portable EXE and clean ZIP.
call "%~dp0scripts\launch-local-build.cmd" Full
exit /b %ERRORLEVEL%
