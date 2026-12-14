@echo off
rem Incremental local release build; tests and ZIP are skipped.
call "%~dp0scripts\launch-local-build.cmd" Fast
exit /b %ERRORLEVEL%
