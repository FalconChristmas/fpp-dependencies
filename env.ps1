# env.ps1 - Windows analog of env.sh.
#
# Dot-source this from build_windows.ps1 and from each submodules/build_*.ps1
# so every library is compiled with the same toolset, flags and output layout:
#
#   . $PSScriptRoot\..\env.ps1
#
# It resolves the Visual Studio install, imports the x64 developer environment
# into the current PowerShell session (so cl/link/cmake/msbuild are on PATH),
# and exports the $FPP_* variables the per-library scripts consume.

$ErrorActionPreference = 'Stop'

# --- output layout ----------------------------------------------------------
# bin\ (DLLs, their PDBs, jq.exe), lib\ (import libraries, pkgconfig\),
# include\ hold what this repo builds; gstreamer\ is GStreamer's own MSVC
# package and php\ PHP's own Windows build. Everything here links GStreamer's
# OpenSSL, zlib and curl, so there is one copy of each.
$Global:FPP_DEPS_DIR = (Resolve-Path $PSScriptRoot).Path
$Global:FPP_LIB_DIR  = Join-Path $FPP_DEPS_DIR 'lib'
$Global:FPP_INC_DIR  = Join-Path $FPP_DEPS_DIR 'include'
$Global:FPP_BIN_DIR  = Join-Path $FPP_DEPS_DIR 'bin'
$Global:FPP_GST_DIR  = Join-Path $FPP_DEPS_DIR 'gstreamer'
$Global:FPP_PHP_DIR  = Join-Path $FPP_DEPS_DIR 'php'
$Global:FPP_DL_DIR   = Join-Path $FPP_DEPS_DIR 'submodules\.downloads'

foreach ($d in @($FPP_LIB_DIR, $FPP_INC_DIR, $FPP_BIN_DIR, $FPP_DL_DIR)) {
    New-Item -ItemType Directory -Force -Path $d | Out-Null
}

$Global:FPP_NUMCPUS = if ($env:NUMBER_OF_PROCESSORS) { $env:NUMBER_OF_PROCESSORS } else { 4 }

# --- toolset ----------------------------------------------------------------
# Visual Studio 2026 (MSVC v14.5x / VS major 18), as xLights uses. The exact
# toolset is recorded in BUILD_INFO.json. FPP_VCVARS_VER can force one (same
# values as vcvars' -vcvars_ver) when bisecting a compiler problem.
$Global:FPP_VCVARS_VER = $env:FPP_VCVARS_VER
$Global:FPP_VS_MIN_VERSION = 18

function Find-VisualStudio {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (-not (Test-Path $vswhere)) {
        throw "env.ps1: vswhere.exe not found. Install Visual Studio 2026."
    }
    # -version constrains to VS 2026+: without it vswhere happily returns an
    # older install and the build fails much later, less clearly.
    $path = & $vswhere -latest -products * `
        -version "[$FPP_VS_MIN_VERSION.0,)" `
        -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 `
        -property installationPath
    if (-not $path) {
        throw ("env.ps1: no Visual Studio 2026 (major >= $FPP_VS_MIN_VERSION) with the C++ x64 " +
               "toolset was found.")
    }
    return $path
}

# Import vcvars64.bat's environment into this PowerShell session. Running the
# .bat directly is useless - it mutates a child cmd.exe and exits - so capture
# `set` output and re-apply it here.
function Import-VsDevEnv {
    param([string]$VsPath)
    if ($env:FPP_VSDEV_IMPORTED -eq $VsPath) { return }   # idempotent across dot-sources
    $vcvars = Join-Path $VsPath 'VC\Auxiliary\Build\vcvars64.bat'
    if (-not (Test-Path $vcvars)) { throw "env.ps1: vcvars64.bat not found at $vcvars" }

    Write-Host "==> Importing VS dev environment ($VsPath)" -ForegroundColor Cyan
    $verArg = ''
    if ($FPP_VCVARS_VER) { $verArg = "-vcvars_ver=$FPP_VCVARS_VER" }
    $out = & cmd.exe /c "`"$vcvars`" $verArg >nul 2>&1 && set"
    if ($LASTEXITCODE -ne 0) { throw "env.ps1: vcvars64.bat failed (exit $LASTEXITCODE)" }
    foreach ($line in $out) {
        if ($line -match '^([^=]+)=(.*)$') {
            Set-Item -Path ("Env:" + $Matches[1]) -Value $Matches[2] -ErrorAction SilentlyContinue
        }
    }
    $env:FPP_VSDEV_IMPORTED = $VsPath
}

$Global:FPP_VS_PATH = Find-VisualStudio
Import-VsDevEnv -VsPath $FPP_VS_PATH

# cmake/ninja ship inside VS, so no separate install is needed once the dev
# environment is imported. Prefer whatever is on PATH, fall back to the bundled
# copies.
function Resolve-Tool {
    param([string]$Name, [string[]]$Fallbacks)
    $c = Get-Command $Name -ErrorAction SilentlyContinue
    if ($c) { return $c.Source }
    foreach ($f in $Fallbacks) { if (Test-Path $f) { return $f } }
    return $null
}
$Global:FPP_CMAKE = Resolve-Tool 'cmake' @(
    (Join-Path $FPP_VS_PATH 'Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe'))
$Global:FPP_MSBUILD = Resolve-Tool 'msbuild' @(
    (Join-Path $FPP_VS_PATH 'MSBuild\Current\Bin\amd64\MSBuild.exe'),
    (Join-Path $FPP_VS_PATH 'MSBuild\Current\Bin\MSBuild.exe'))
if (-not $FPP_CMAKE)   { throw "env.ps1: cmake not found (looked on PATH and in the VS install)." }
if (-not $FPP_MSBUILD) { throw "env.ps1: msbuild not found (looked on PATH and in the VS install)." }

# --- helpers used by the per-library scripts --------------------------------

# Run a native command and fail the script if it returns non-zero. PowerShell
# does NOT do this by default - $ErrorActionPreference has no effect on native
# exit codes - so without this a failed compile scrolls by and the packaging
# step ships a bundle with a missing library.
# Deliberately a SIMPLE function (no [Parameter()] attributes): an advanced
# function binds parameters, so a pass-through flag that prefix-matches a
# parameter name would be swallowed.
function Invoke-Checked {
    if ($args.Count -lt 1) { throw "Invoke-Checked: no command given" }
    $exe = $args[0]
    # [object[]] is load-bearing: PowerShell unrolls a one-element array out
    # of an if-block, and splatting a string splats its characters.
    [object[]]$rest = if ($args.Count -gt 1) { $args[1..($args.Count - 1)] } else { @() }
    Write-Host "    $exe $($rest -join ' ')" -ForegroundColor DarkGray
    & $exe @rest
    if ($LASTEXITCODE -ne 0) {
        throw "command failed (exit $LASTEXITCODE): $exe $($rest -join ' ')"
    }
}

# Configure, build and install a CMake project into the bundle with Ninja.
# Shared libraries against the dynamic CRT (/MD), optimised, with PDBs (for
# crash reports) installed next to the DLLs.
function Install-CMakeProject {
    param(
        [Parameter(Mandatory)][string]$Source,
        [Parameter(Mandatory)][string]$BuildDir,
        [string[]]$Options = @()
    )
    if (-not (Test-Path $Source)) { throw "Install-CMakeProject: source not found: $Source" }
    Remove-Item -Recurse -Force $BuildDir -ErrorAction SilentlyContinue
    # CMP0141 forced NEW: projects that declare an older minimum ignore
    # CMAKE_MSVC_DEBUG_INFORMATION_FORMAT outright otherwise.
    $cfgArgs = @('-S', $Source, '-B', $BuildDir, '-G', 'Ninja',
                 '-DCMAKE_BUILD_TYPE=Release',
                 '-DBUILD_SHARED_LIBS=ON',
                 '-DBUILD_TESTING=OFF',
                 '-DCMAKE_POLICY_DEFAULT_CMP0141=NEW',
                 '-DCMAKE_POLICY_DEFAULT_CMP0091=NEW',
                 '-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreadedDLL',
                 '-DCMAKE_MSVC_DEBUG_INFORMATION_FORMAT=ProgramDatabase',
                 '-DCMAKE_SHARED_LINKER_FLAGS_RELEASE=/DEBUG /OPT:REF /OPT:ICF',
                 '-DCMAKE_EXE_LINKER_FLAGS_RELEASE=/DEBUG /OPT:REF /OPT:ICF',
                 '-DCMAKE_POLICY_VERSION_MINIMUM=3.5',
                 "-DCMAKE_INSTALL_PREFIX=$FPP_DEPS_DIR",
                 "-DCMAKE_PREFIX_PATH=$FPP_DEPS_DIR;$FPP_GST_DIR") + $Options
    Invoke-Checked $FPP_CMAKE @cfgArgs
    Invoke-Checked $FPP_CMAKE --build $BuildDir --parallel $FPP_NUMCPUS
    Invoke-Checked $FPP_CMAKE --install $BuildDir
    # The PDBs, which cmake --install leaves out.
    Get-ChildItem $BuildDir -Recurse -Filter *.pdb |
        Where-Object { Test-Path (Join-Path $FPP_BIN_DIR ($_.BaseName + '.dll')) } |
        ForEach-Object { Copy-Item $_.FullName $FPP_BIN_DIR -Force }
    Remove-Item -Recurse -Force $BuildDir
}

# Copy a build product into the bundle, failing loudly if it is not there.
function Install-Artifact {
    param([Parameter(Mandatory)][string]$Path,
          [Parameter(Mandatory)][string]$Destination,
          [string]$NewName)
    if (-not (Test-Path $Path)) { throw "expected build product not found: $Path" }
    New-Item -ItemType Directory -Force -Path $Destination | Out-Null
    if ($NewName) { Copy-Item $Path (Join-Path $Destination $NewName) -Force }
    else          { Copy-Item $Path $Destination -Force -Recurse }
}

# Read a pin file (key=value, '#' comments): Read-Pin GSTREAMER_VERSION version,windows_sha256
function Read-Pin {
    param([Parameter(Mandatory)][string]$File, [Parameter(Mandatory)][string[]]$Keys)
    $path = Join-Path $FPP_DEPS_DIR $File
    if (-not (Test-Path $path)) { throw "$File missing at $path" }
    $pin = @{}
    foreach ($line in Get-Content $path) {
        if ($line -match '^\s*([a-z0-9_]+)\s*=\s*(\S+)\s*$') { $pin[$Matches[1]] = $Matches[2] }
    }
    foreach ($key in $Keys) {
        if (-not $pin[$key]) { throw "${File}: '$key' is missing" }
    }
    return $pin
}

# Copies of every Windows download, under the same file names, as assets of
# this repo's "mirror" release. Get-Pinned falls back to them when the
# official address fails or serves something other than the pinned file
# (GitHub's runners were once served a cut-off GStreamer installer, every
# time, by the official server). Each copy is checked against the same pin,
# so the mirror can only ever supply the identical file.
$Global:FPP_MIRROR_URL = 'https://github.com/FalconChristmas/fpp-dependencies/releases/download/mirror'

# Download URL to FILE (in submodules\.downloads) and check its sha256.
# Each attempt tries the official URL, then the mirror; attempts are retried,
# spaced out, on a failed connection AND on a wrong checksum.
function Get-Pinned {
    param([Parameter(Mandatory)][string]$Url, [Parameter(Mandatory)][string]$File,
          [Parameter(Mandatory)][string]$Sha256)
    $path = Join-Path $FPP_DL_DIR $File
    $want = $Sha256.ToUpper()
    if ((Test-Path $path) -and (Get-FileHash $path -Algorithm SHA256).Hash -eq $want) { return $path }
    $ProgressPreference = 'SilentlyContinue'   # Invoke-WebRequest is 10x slower drawing progress
    $sources = @($Url, "$FPP_MIRROR_URL/$File")
    $delays = 0, 15, 60, 180
    $why = @()
    for ($i = 0; $i -lt $delays.Count; $i++) {
        if ($delays[$i]) {
            Write-Host "    attempt $i failed; retrying in $($delays[$i])s" -ForegroundColor Yellow
            Start-Sleep -Seconds $delays[$i]
        }
        $why = @()
        foreach ($src in $sources) {
            Remove-Item $path -Force -ErrorAction SilentlyContinue
            Write-Host "    downloading $src" -ForegroundColor DarkGray
            try { $resp = Invoke-WebRequest -UseBasicParsing -TimeoutSec 600 -Uri $src -OutFile $path -PassThru }
            catch {
                $why += "${src}: $($_.Exception.Message)"
                Write-Host "      $($why[-1])" -ForegroundColor Yellow
                continue
            }
            $got = (Get-FileHash $path -Algorithm SHA256).Hash
            if ($got -eq $want) { return $path }
            # Say what arrived instead: a cut-off file, or a page some filter
            # served with status 200 (its type and first bytes tell which).
            $bytes = [IO.File]::ReadAllBytes($path)
            $first = -join ($bytes[0..([Math]::Min(159, $bytes.Length - 1))] | ForEach-Object { if ($_ -ge 32 -and $_ -lt 127) { [char]$_ } else { '.' } })
            $why += "${src}: got $($bytes.Length) bytes (HTTP $($resp.StatusCode), $($resp.Headers['Content-Type'])) " +
                    "with sha256 $got, expected $Sha256; it begins: $first"
            Write-Host "      $($why[-1])" -ForegroundColor Yellow
        }
    }
    Remove-Item $path -Force -ErrorAction SilentlyContinue
    throw "downloading $File failed $($delays.Count) times from every source; last: $($why -join ' | ')"
}

# Run an Inno Setup installer silently into a scratch folder, copy what it
# installed, and uninstall it again, so nothing stays registered on the
# machine (GStreamer's and GraphicsMagick's installers write uninstall
# entries and environment variables).
function Install-InnoSetup {
    param([Parameter(Mandatory)][string]$Installer, [Parameter(Mandatory)][string]$Destination,
          [string[]]$Extra = @())
    $scratch = Join-Path $env:TEMP ("fpp-deps-inno-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $log = "$scratch.log"
    $argList = @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/CURRENTUSER',
                 "/DIR=`"$scratch`"", "/LOG=`"$log`"") + $Extra
    $p = Start-Process -FilePath $Installer -ArgumentList $argList -Wait -PassThru
    if ($p.ExitCode -ne 0) { throw "$(Split-Path -Leaf $Installer) failed (exit $($p.ExitCode), see $log)" }
    try {
        Remove-Item -Recurse -Force $Destination -ErrorAction SilentlyContinue
        New-Item -ItemType Directory -Force -Path $Destination | Out-Null
        Get-ChildItem $scratch | Where-Object { $_.Name -notlike 'unins*' } |
            ForEach-Object { Copy-Item $_.FullName $Destination -Recurse -Force }
    } finally {
        $un = Get-ChildItem $scratch -Filter 'unins*.exe' | Select-Object -First 1
        if ($un) {
            $u = Start-Process -FilePath $un.FullName -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART' -Wait -PassThru
            if ($u.ExitCode -ne 0) { Write-Warning "uninstalling $(Split-Path -Leaf $Installer) failed (exit $($u.ExitCode))" }
        }
        Start-Sleep -Seconds 2
        Remove-Item -Recurse -Force $scratch -ErrorAction SilentlyContinue
        # GStreamer's installer, run per user, puts its environment variable
        # under HKCU\SYSTEM\...\Session Manager\Environment; its uninstaller
        # removes the value but leaves the keys it created.
        $sm = 'HKCU:\SYSTEM\CurrentControlSet\Control\Session Manager'
        if ((Test-Path "$sm\Environment") -and (Get-Item "$sm\Environment").ValueCount -eq 0 -and
            (Get-Item "$sm\Environment").SubKeyCount -eq 0 -and (Get-Item $sm).ValueCount -eq 0 -and
            (Get-Item $sm).SubKeyCount -eq 1) {
            Remove-Item -Recurse $sm
        }
    }
}

$Global:FPP_MSVC_VERSION = $env:VCToolsVersion
Write-Host ("env.ps1: VS={0} msvc={1} cpus={2}" -f $FPP_VS_PATH, $FPP_MSVC_VERSION, $FPP_NUMCPUS) -ForegroundColor DarkGray
