param(
    [ValidateSet('Fast','Full')]
    [string]$Mode = 'Full'
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$root = Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $root
$log = Join-Path $root 'local-build.log'
$exitCode = 0
$stage = $null
$transcript = $false

function Run([string]$exe, [string[]]$arguments) {
    Write-Host "> $exe $($arguments -join ' ')" -ForegroundColor Cyan
    $ErrorActionPreference = 'Continue'
    & $exe @arguments
    if ($LASTEXITCODE -ne 0) { throw "Command failed ($LASTEXITCODE): $exe $($arguments -join ' ')" }
}

function Ensure-Frontend {
    $frontend = Join-Path $root 'frontend'
    $stamp = Join-Path $frontend 'node_modules\.art-local-build-lock'
    $hash = (Get-FileHash (Join-Path $frontend 'package.json')).Hash + ':' +
        (Get-FileHash (Join-Path $frontend 'package-lock.json')).Hash
    if ($Mode -eq 'Fast' -and (Test-Path -LiteralPath $stamp) -and
        ((Get-Content -LiteralPath $stamp -Raw).Trim() -eq $hash)) {
        Write-Host '[OK] Frontend dependencies unchanged.'
        return
    }
    Run 'npm.cmd' @('--prefix', $frontend, 'ci', '--no-audit', '--no-fund')
    Set-Content -LiteralPath $stamp -Value $hash -Encoding ASCII
}

try {
    Start-Transcript -Path $log -Force | Out-Null
    $transcript = $true
    Write-Host "Art Studio - $Mode Windows Portable Builder" -ForegroundColor Green
    if (-not (Get-Command cargo.exe -ErrorAction SilentlyContinue)) {
        foreach ($homePath in @($env:CARGO_HOME, (Join-Path $env:USERPROFILE '.cargo'))) {
            if ($homePath -and (Test-Path (Join-Path $homePath 'bin\cargo.exe'))) {
                $env:Path = "$(Join-Path $homePath 'bin');$env:Path"
                break
            }
        }
    }
    foreach ($tool in @('node.exe','npm.cmd','cargo.exe','rustc.exe','git.exe','link.exe')) {
        if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) { throw "Missing command: $tool" }
    }
    if (-not ($env:LIB -split ';' | Where-Object { $_ -and (Test-Path (Join-Path $_ 'kernel32.lib')) })) {
        throw 'Windows SDK libraries not found. Use the BAT launcher with x64 C++ Build Tools installed.'
    }
    $nodeVersion = (& node.exe -p 'process.versions.node').Trim()
    if ($LASTEXITCODE -ne 0 -or $nodeVersion -notmatch '^24\.') {
        throw "Art Studio requires Node.js 24 for this builder. Found $nodeVersion."
    }
    if (Get-Process -Name 'Art-Studio','art-studio-desktop','art-server' -ErrorAction SilentlyContinue) {
        throw 'Close Art Studio and any standalone art-server before building.'
    }

    $configPath = Join-Path $root 'desktop\src-tauri\tauri.conf.json'
    $config = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
    $version = [string]$config.version
    if ($version -notmatch '^\d+\.\d+\.\d+([-+][0-9A-Za-z.-]+)?$' -or $config.mainBinaryName -ne 'Art-Studio') {
        throw 'Unexpected desktop version or binary name; review the portable builder.'
    }
    Run 'git.exe' @('rev-parse','HEAD')
    $targetRoot = Join-Path $root 'desktop\src-tauri\target'
    $manifest = Join-Path $root 'desktop\src-tauri\Cargo.toml'
    $triple = 'x86_64-pc-windows-msvc'
    Ensure-Frontend
    if ($Mode -eq 'Full') {
        Run 'npm.cmd' @('--prefix','frontend','run','lint')
        Run 'npm.cmd' @('--prefix','frontend','test')
        Run 'cargo.exe' @('test','--workspace','--locked')
        Run 'cargo.exe' @('clippy','--workspace','--all-targets','--locked','--','-D','warnings')
    }
    Run 'npm.cmd' @('--prefix','frontend','run','build')
    if ($Mode -eq 'Full') {
        Run 'cargo.exe' @('test','--manifest-path',$manifest,'--locked','--target-dir',$targetRoot,'--target',$triple)
    }
    # The Rust package name differs from the shipped executable name. Direct Cargo
    # compilation skips the signed NSIS packaging step while retaining Tauri.
    Run 'cargo.exe' @('build','--release','--locked','--manifest-path',$manifest,'--target-dir',$targetRoot,'--target',$triple,'--bin','art-studio-desktop')
    $exe = Join-Path $targetRoot "$triple\release\art-studio-desktop.exe"
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { throw "Compiled executable missing: $exe" }

    # Pin the upstream portable bootstrap archive, not the app binary or model weights.
    # Review this pin if the bundled runtime manifest changes upstream.
    $runtimeVersion = '0.0.1'
    $runtimeHash = 'e0629b8433579781bfbf3dbfb382a9b3367cfb3c5bb0ae63f315b998e4d678b8'
    $runtimeFiles = @('MSVCP140.dll','MSVCP140_1.dll','MSVCP140_CODECVT_IDS.dll','VCOMP140.DLL','VCRUNTIME140.dll','VCRUNTIME140_1.dll')
    $cache = Join-Path $targetRoot "local-builder-runtime\$runtimeVersion"
    New-Item -ItemType Directory -Path $cache -Force | Out-Null
    $runtimeZip = Join-Path $cache 'upstream.zip'
    if (-not (Test-Path -LiteralPath $runtimeZip)) {
        $url = "https://github.com/timoncool/art-studio/releases/download/v$runtimeVersion/Art-Studio-$runtimeVersion-portable-windows-x64.zip"
        Write-Host '[INFO] Downloading upstream bootstrap runtime (about 24 MB).'
        $pending = "$runtimeZip.download"
        try {
            Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $pending
            if ((Get-FileHash -LiteralPath $pending -Algorithm SHA256).Hash -ne $runtimeHash) { throw 'Upstream portable archive SHA-256 mismatch.' }
            Move-Item -LiteralPath $pending -Destination $runtimeZip -Force
        } finally {
            Remove-Item -LiteralPath $pending -Force -ErrorAction SilentlyContinue
        }
    }
    if ((Get-FileHash -LiteralPath $runtimeZip -Algorithm SHA256).Hash -ne $runtimeHash) {
        throw "Cached upstream archive SHA-256 mismatch. Delete $runtimeZip and rerun."
    }

    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    . (Join-Path $PSScriptRoot 'windows-portable-zip.ps1')
    $stage = Join-Path $targetRoot ('local-portable-stage-' + [guid]::NewGuid().ToString('N'))
    $engine = Join-Path $stage 'models\engine'
    New-Item -ItemType Directory -Path $engine,(Join-Path $stage 'frontend') -Force | Out-Null
    Copy-Item -LiteralPath $exe -Destination (Join-Path $stage 'Art-Studio.exe')
    Copy-Item -LiteralPath (Join-Path $root 'frontend\dist') -Destination (Join-Path $stage 'frontend\dist') -Recurse
    New-Item -ItemType File -Path (Join-Path $stage 'portable.flag') | Out-Null
    $archive = [IO.Compression.ZipFile]::OpenRead($runtimeZip)
    try {
        foreach ($file in $runtimeFiles) {
            $entry = $archive.GetEntry("models/engine/$file")
            if (-not $entry -or $entry.Length -le 0) { throw "Upstream archive lacks models/engine/$file" }
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, (Join-Path $engine $file))
        }
    } finally { $archive.Dispose() }
    if (-not (Test-Path (Join-Path $stage 'frontend\dist\index.html'))) { throw 'Frontend build missing index.html.' }

    # Use the existing release test to check the shipped runtime against the manifest.
    if ($Mode -eq 'Full') {
        $previousStaging = $env:ART_RELEASE_STAGING
        $env:ART_RELEASE_STAGING = $stage
        try {
            Run 'cargo.exe' @('test','-p','art-server','--locked','--lib','setup::tests::the_release_staging_carries_every_bundled_file','--','--ignored')
        } finally { $env:ART_RELEASE_STAGING = $previousStaging }
    }

    $out = Join-Path $root 'LOCAL-BUILDS'
    $portable = Join-Path $out 'Art-Studio-portable'
    $zipPath = Join-Path $out "Art-Studio-$version-portable-windows-x64.zip"
    New-Item -ItemType Directory -Path $out -Force | Out-Null
    if ($Mode -eq 'Full') {
        # Archive only the clean build, never the live portable data directory.
        $tempZip = Join-Path $stage '..'
        $tempZip = Join-Path $tempZip ("local-package-" + [guid]::NewGuid().ToString('N') + '.zip')
        try {
            $zip = [IO.Compression.ZipFile]::Open($tempZip,[IO.Compression.ZipArchiveMode]::Create)
            try {
                $prefixLength = $stage.Length + 1
                Get-ChildItem -LiteralPath $stage -File -Recurse | ForEach-Object {
                    $entryName = $_.FullName.Substring($prefixLength).Replace('\','/')
                    [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip,$_.FullName,$entryName,[IO.Compression.CompressionLevel]::Optimal)
                }
            } finally { $zip.Dispose() }
            Assert-WindowsPortableZip $tempZip
            Move-Item -LiteralPath $tempZip -Destination $zipPath -Force
        } finally { Remove-Item -LiteralPath $tempZip -Force -ErrorAction SilentlyContinue }
    }

    # Keep models, library, settings, projects and other app data between both modes.
    # Only the frontend's generated assets are mirrored; never mirror the model directory.
    New-Item -ItemType Directory -Path (Join-Path $portable 'frontend\dist'),(Join-Path $portable 'models\engine') -Force | Out-Null
    & robocopy.exe (Join-Path $stage 'frontend\dist') (Join-Path $portable 'frontend\dist') /MIR /R:2 /W:1 /NFL /NDL /NJH /NJS /NP
    if ($LASTEXITCODE -ge 8) { throw "Frontend copy failed: robocopy exit $LASTEXITCODE" }
    foreach ($file in $runtimeFiles) {
        Copy-Item -LiteralPath (Join-Path $engine $file) -Destination (Join-Path $portable "models\engine\$file") -Force
    }
    Copy-Item -LiteralPath (Join-Path $stage 'portable.flag') -Destination $portable -Force
    Copy-Item -LiteralPath (Join-Path $stage 'Art-Studio.exe') -Destination $portable -Force
    if ($Mode -eq 'Fast' -and (Test-Path -LiteralPath $zipPath)) {
        Remove-Item -LiteralPath $zipPath -Force
    }
    Write-Host "[OK] $Mode build complete: $portable\Art-Studio.exe" -ForegroundColor Green
    if ($Mode -eq 'Full') { Write-Host "[OK] Portable ZIP: $zipPath" -ForegroundColor Green }
    Write-Host "Log: $log"
    Start-Process explorer.exe -ArgumentList ('"' + $out + '"')
} catch {
    $exitCode = 1
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "Log: $log" -ForegroundColor Yellow
} finally {
    if ($stage) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
    if ($transcript) { Stop-Transcript | Out-Null }
}
exit $exitCode
