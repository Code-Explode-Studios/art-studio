# Local Windows portable builds

These are development builds, not signed upstream releases. On Windows 10/11 x64, install Node.js 24, Rust stable MSVC, Visual Studio C++ Build Tools with Windows SDK, Git and WebView2 Runtime. Pull the fork in GitHub Desktop, close any running Art Studio instance, and double-click one of the root BAT files.

- FAST-BUILD.bat: reuse unchanged npm dependencies and incremental Cargo compilation; skip tests and ZIP.
- FULL-BUILD.bat: refresh npm dependencies, run frontend lint/tests, workspace Rust tests and Clippy, desktop tests, validate release staging, and produce a clean ZIP.

Both produce LOCAL-BUILDS/Art-Studio-portable/Art-Studio.exe. The folder name is deliberately stable so models, settings and generated work survive rebuilds. Only the executable, generated frontend and six VC++ runtime files are refreshed. Do not move the executable away from its frontend or delete portable.flag. The full ZIP contains a clean bootstrap package, not downloaded weights or personal data. First run downloads the selected inference engine and models using the existing setup wizard.

The builder compiles the fork's Rust desktop/service and React frontend, not stable-diffusion.cpp itself. It downloads the pinned, SHA-256-verified upstream portable ZIP once to extract only its six bootstrap DLLs. No original EXE is copied; no updater signing key, NSIS installer or Python is needed. If the upstream bundled runtime changes, review the pin in scripts/build-local-windows.ps1. Portable mode cannot install upstream app updates in place; continue to update your fork through GitHub Desktop, not the upstream release link.

Review local-build.log if a build fails. Never commit models, workspaces or the output folder. To inspect the running app with an MCP client, connect to http://127.0.0.1:8798/mcp and start with studio_status. A build alone does not verify image-generation performance or model compatibility.
