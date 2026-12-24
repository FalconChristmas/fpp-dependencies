<#
build_windows.ps1 - Windows analog of build.sh.

Builds the Windows x64 dependency bundle from the SAME pins the macOS leg
uses (submodule commits and the *_VERSION files), so the two platforms cannot
drift. Publishes output\fpp-windows-dependencies-x64.zip.

Toolset: Visual Studio 2026 (MSVC), x64, DLLs against the dynamic CRT (/MD),
Release with PDBs. Downloaded rather than built: GStreamer (its MSVC
package), PHP (its own Windows build), jq, busybox-w32, FFmpeg's programs and
git. GraphicsMagick and PThreads4W
come from vcpkg (VCPKG_VERSION).

Usage:
  powershell -File .\build_windows.ps1                 # everything
  powershell -File .\build_windows.ps1 -Only zstd,drogon
  powershell -File .\build_windows.ps1 -SkipPackage    # build, don't zip
#>
[CmdletBinding()]
param(
    [string[]]$Only,
    [switch]$SkipPackage
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\env.ps1"

# In build order: GStreamer first (its OpenSSL, zlib and curl are what the
# others link), vcpkg before mosquitto (PThreads4W).
$Libraries = @(
    @{ Name = 'gstreamer'; Script = 'install_gstreamer.ps1'; Submodule = @() }
    @{ Name = 'vcpkg';     Script = 'build_vcpkg.ps1';       Submodule = @() }
    @{ Name = 'zstd';      Script = 'build_zstd.ps1';        Submodule = 'submodules/zstd' }
    @{ Name = 'jsoncpp';   Script = 'build_jsoncpp.ps1';     Submodule = 'submodules/jsoncpp' }
    @{ Name = 'brotli';    Script = 'build_brotli.ps1';      Submodule = 'submodules/brotli' }
    @{ Name = 'cares';     Script = 'build_cares.ps1';       Submodule = 'submodules/c-ares' }
    @{ Name = 'mosquitto'; Script = 'build_mosquitto.ps1';   Submodule = 'submodules/mosquitto' }
    @{ Name = 'libusb';    Script = 'build_libusb.ps1';      Submodule = 'submodules/libusb' }
    @{ Name = 'drogon';    Script = 'build_drogon.ps1';      Submodule = 'submodules/drogon' }
    @{ Name = 'php';       Script = 'install_php.ps1';       Submodule = @() }
    @{ Name = 'jq';        Script = 'install_jq.ps1';        Submodule = @() }
    @{ Name = 'busybox';   Script = 'install_busybox.ps1';   Submodule = @() }
    # Downloaded (BtbN); the submodule is checked out, shallow, only for the
    # source that licenses\ffmpeg\ carries.
    @{ Name = 'ffmpeg';    Script = 'install_ffmpeg.ps1';    Submodule = 'submodules/ffmpeg' }
    @{ Name = 'git';       Script = 'install_git.ps1';       Submodule = @() }
)

# --- version-sync gate ------------------------------------------------------
# jq is built from submodules/jq on macOS and downloaded here, so JQ_VERSION's
# tag and the submodule's recorded commit must agree: read the commit straight
# out of the superproject tree (the submodule need not be checked out) and
# resolve the tag upstream.
function Test-JqSync {
    $pin = Read-Pin JQ_VERSION version
    Push-Location $PSScriptRoot
    try {
        # 'Continue' so git's stderr outside a checkout isn't a terminating error.
        $ErrorActionPreference = 'Continue'
        & git rev-parse --verify -q HEAD 2>&1 | Out-Null
        $ErrorActionPreference = 'Stop'
        if ($LASTEXITCODE -ne 0) {
            Write-Warning "not a git checkout with a commit: jq's pin can't be checked against submodules/jq"
            return
        }
        $entry = & git ls-tree HEAD submodules/jq
        if (-not $entry) { throw "submodules/jq is not a tracked submodule" }
        $recorded = ($entry -split '\s+')[2]
        $url = & git config -f .gitmodules --get submodule.submodules/jq.url
        $expected = $null
        foreach ($ref in @("refs/tags/$($pin.version)^{}", "refs/tags/$($pin.version)")) {
            $line = & git ls-remote $url $ref 2>$null | Select-Object -First 1
            if ($line) { $expected = ($line -split '\s+')[0]; break }
        }
        if (-not $expected) { throw "jq tag '$($pin.version)' not found at $url" }
        if ($recorded -ne $expected) {
            throw ("jq version skew: JQ_VERSION says '$($pin.version)' ($($expected.Substring(0,10))) but " +
                   "submodules/jq is pinned to $($recorded.Substring(0,10)).")
        }
        Write-Host "    jq pin OK: $($pin.version)" -ForegroundColor DarkGray
    } finally { Pop-Location }
}

# FFmpeg: macOS builds submodules/ffmpeg, Windows downloads BtbN's build of
# FFMPEG_VERSION's commit, so the submodule's recorded commit must be the one
# the version's -g<hash> names.
function Test-FFmpegSync {
    $pin = Read-Pin FFMPEG_VERSION version
    $want = $pin.version -replace '^.*-g', ''
    Push-Location $PSScriptRoot
    try {
        $ErrorActionPreference = 'Continue'
        & git rev-parse --verify -q HEAD 2>&1 | Out-Null
        $ErrorActionPreference = 'Stop'
        if ($LASTEXITCODE -ne 0) {
            Write-Warning "not a git checkout with a commit: FFmpeg's pin can't be checked against submodules/ffmpeg"
            return
        }
        $entry = & git ls-tree HEAD submodules/ffmpeg
        if (-not $entry) { throw "submodules/ffmpeg is not a tracked submodule" }
        $recorded = ($entry -split '\s+')[2]
        if (-not $recorded.StartsWith($want)) {
            throw ("FFmpeg version skew: FFMPEG_VERSION says '$($pin.version)' but submodules/ffmpeg is pinned to " +
                   "$($recorded.Substring(0,10)).")
        }
        Write-Host "    ffmpeg pin OK: $($pin.version)" -ForegroundColor DarkGray
    } finally { Pop-Location }
}

# --- submodule checkout -----------------------------------------------------
# Only what the selected steps build; jq's (with oniguruma) is macOS-only.
function Initialize-Submodules {
    param([string[]]$Paths)
    # A submodule counts as present when its folder has anything in it (a
    # checkout, or a source tree copied in without git).
    $needed = @($Paths | Where-Object {
        $_ -and -not (Get-ChildItem (Join-Path $PSScriptRoot ($_ -replace '/', '\')) -Force -ErrorAction SilentlyContinue | Select-Object -First 1)
    })
    if ($needed.Count -eq 0) { Write-Host "    all required submodules already checked out" -ForegroundColor DarkGray; return }
    Write-Host ("    initialising: {0}" -f ($needed -join ', ')) -ForegroundColor DarkGray
    Push-Location $PSScriptRoot
    try {
        $gitArgs = @('submodule', 'update', '--init', '--depth', '1') + $needed
        Invoke-Checked git @gitArgs
    } finally { Pop-Location }
}

# `powershell -File script.ps1 -Only a,b` passes the list as ONE string.
$onlyNames = @()
if ($Only) { $onlyNames = @($Only | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
$selected = if ($onlyNames) { $Libraries | Where-Object { $onlyNames -contains $_.Name } } else { $Libraries }
if ($onlyNames) {
    $unknown = $onlyNames | Where-Object { $_ -notin ($Libraries | ForEach-Object { $_.Name }) }
    if ($unknown) {
        throw "build_windows: unknown -Only value(s): $($unknown -join ', '). Known: $(($Libraries | ForEach-Object { $_.Name }) -join ', ')"
    }
}

# --- clean ------------------------------------------------------------------
# A full build starts from an empty tree, so a header or DLL that moved
# between versions can't linger and shadow the current one.
if (-not $onlyNames) {
    Write-Host "==> Cleaning previous output tree" -ForegroundColor Cyan
    foreach ($d in @($FPP_LIB_DIR, $FPP_INC_DIR, $FPP_BIN_DIR, $FPP_GST_DIR, $FPP_PHP_DIR, (Join-Path $FPP_DEPS_DIR 'git'), (Join-Path $FPP_DEPS_DIR 'licenses'))) {
        Remove-Item -Recurse -Force $d -ErrorAction SilentlyContinue
    }
    foreach ($d in @($FPP_LIB_DIR, $FPP_INC_DIR, $FPP_BIN_DIR)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
}

Write-Host "==> Checking out submodules" -ForegroundColor Cyan
Initialize-Submodules -Paths (@($selected | ForEach-Object { $_.Submodule }) | Select-Object -Unique)

Write-Host "==> Checking cross-platform version pins" -ForegroundColor Cyan
Test-JqSync
Test-FFmpegSync

$logDir = Join-Path $PSScriptRoot 'submodules'
foreach ($lib in $selected) {
    $script = Join-Path $logDir $lib.Script
    if (-not (Test-Path $script)) { throw "build_windows: $($lib.Name) has no Windows build script ($($lib.Script))" }
    Write-Host ""
    Write-Host ("=" * 70) -ForegroundColor Cyan
    Write-Host "==> $($lib.Name)" -ForegroundColor Cyan
    Write-Host ("=" * 70) -ForegroundColor Cyan
    $log = Join-Path $logDir ("build_" + $lib.Name + "_win.log")
    # With 'Stop', any stderr line from a child (a CMake warning) would abort
    # the build; the exit code, checked below, is the real signal.
    $prevEAP = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & powershell -NoProfile -ExecutionPolicy Bypass -File $script 2>&1 | Tee-Object -FilePath $log
        $rc = $LASTEXITCODE
    } finally { $ErrorActionPreference = $prevEAP }
    if ($rc -ne 0) { throw "build_windows: $($lib.Name) failed (rc=$rc, see $log)" }
}

# --- stamp ------------------------------------------------------------------
Push-Location $PSScriptRoot
$ErrorActionPreference = 'Continue'   # git's stderr outside a checkout must not be fatal
try { $subs = @(& git submodule status 2>&1 | Where-Object { $_ -is [string] } | ForEach-Object { $_.Trim() }) }
finally { $ErrorActionPreference = 'Stop'; Pop-Location }
$stamp = [ordered]@{
    built_utc      = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    msvc_version   = $FPP_MSVC_VERSION
    vs_path        = $FPP_VS_PATH
    gstreamer      = (Read-Pin GSTREAMER_VERSION version).version
    php            = (Read-Pin PHP_VERSION version).version
    graphicsmagick = (Read-Pin GRAPHICSMAGICK_VERSION version).version
    jq             = (Read-Pin JQ_VERSION version).version
    busybox        = (Read-Pin BUSYBOX_VERSION version).version
    ffmpeg         = (Read-Pin FFMPEG_VERSION version).version
    git            = (Read-Pin GIT_VERSION windows_release).windows_release
    vcpkg          = (Read-Pin VCPKG_VERSION commit).commit
    submodules     = $subs
}
$stamp | ConvertTo-Json | Set-Content (Join-Path $PSScriptRoot 'BUILD_INFO.json')

# --- verify -----------------------------------------------------------------
if ($onlyNames) {
    Write-Host "==> Skipping bundle verification (-Only build is partial)" -ForegroundColor DarkGray
} else {
    Write-Host "==> Verifying the bundle is relocatable and usable" -ForegroundColor Cyan
    & "$PSScriptRoot\verify_bundle.ps1" -Bundle $PSScriptRoot
}

# --- package ----------------------------------------------------------------
if (-not $SkipPackage -and -not $onlyNames) {
    $output = Join-Path $PSScriptRoot 'output'
    Remove-Item -Recurse -Force $output -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Force -Path $output | Out-Null
    $stage = Join-Path $output 'fpp-windows-dependencies'
    New-Item -ItemType Directory -Force -Path $stage | Out-Null
    foreach ($d in @('lib', 'include', 'bin', 'gstreamer', 'php', 'git', 'licenses')) {
        $src = Join-Path $PSScriptRoot $d
        if (Test-Path $src) { Copy-Item $src $stage -Recurse -Force }
    }
    Copy-Item (Join-Path $PSScriptRoot 'BUILD_INFO.json') $stage -Force
    $zip = Join-Path $output 'fpp-windows-dependencies-x64.zip'
    Write-Host "==> Packaging $zip" -ForegroundColor Cyan
    # bsdtar (in-box on Windows 10+) is much faster than Compress-Archive.
    Push-Location $output
    try { Invoke-Checked tar -a -c -f $zip 'fpp-windows-dependencies' } finally { Pop-Location }
    Remove-Item -Recurse -Force $stage
    Write-Host ("    Wrote {0} ({1:N0} MB)" -f $zip, ((Get-Item $zip).Length / 1MB)) -ForegroundColor Green
}

Write-Host ""
Write-Host "==> Windows dependency build complete." -ForegroundColor Green
