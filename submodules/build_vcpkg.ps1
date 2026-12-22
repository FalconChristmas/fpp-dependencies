# build_vcpkg.ps1 - the Windows leg's vcpkg ports (VCPKG_VERSION): Magick++
# (GraphicsMagick) and PThreads4W, built with this Visual Studio as DLLs
# against the dynamic CRT, then copied into the bundle.
#
# vcpkg builds GraphicsMagick's own image libraries (zlib1, libpng16, jpeg62,
# tiff, freetype, libwebp, bz2). Their DLL names differ from GStreamer's
# (z-1.dll, png16-16.dll, ...), so the two sets sit side by side in bin\
# without clashing; only their DLLs are copied, not their headers or import
# libraries, so nothing else in the bundle links them by mistake.

. "$PSScriptRoot\..\env.ps1"

$pin = Read-Pin VCPKG_VERSION commit
$gmPin = Read-Pin GRAPHICSMAGICK_VERSION version
$root = Join-Path $PSScriptRoot '.vcpkg'
$manifest = Join-Path $PSScriptRoot 'vcpkg'
$installRoot = Join-Path $PSScriptRoot '.vcpkg-installed'
$triplet = 'x64-windows-fpp'

if (-not (Test-Path (Join-Path $root '.git'))) {
    Invoke-Checked git clone --filter=blob:none --no-checkout https://github.com/microsoft/vcpkg.git $root
}
Push-Location $root
try {
    & git cat-file -e "$($pin.commit)^{commit}" 2>$null
    if ($LASTEXITCODE -ne 0) { Invoke-Checked git fetch --filter=blob:none origin $pin.commit }
    Invoke-Checked git checkout -q -f $pin.commit
    Invoke-Checked cmd.exe /c bootstrap-vcpkg.bat -disableMetrics
} finally { Pop-Location }

# The baseline in vcpkg.json must be the pinned commit, or the ports built
# are not the ones VCPKG_VERSION names.
$baseline = (Get-Content (Join-Path $manifest 'vcpkg.json') -Raw | ConvertFrom-Json).'builtin-baseline'
if ($baseline -ne $pin.commit) { throw "submodules\vcpkg\vcpkg.json's builtin-baseline ($baseline) is not VCPKG_VERSION's commit ($($pin.commit))" }
$portVersion = (Get-Content (Join-Path $root 'ports\graphicsmagick\vcpkg.json') -Raw | ConvertFrom-Json).version
if ($portVersion -ne $gmPin.version) {
    throw "vcpkg $($pin.commit.Substring(0,10)) has graphicsmagick $portVersion, GRAPHICSMAGICK_VERSION says $($gmPin.version)"
}

$env:VCPKG_VISUAL_STUDIO_PATH = $FPP_VS_PATH
$env:VCPKG_DISABLE_METRICS = '1'
$env:VCPKG_ROOT = $root   # the Visual Studio dev environment sets its own
Invoke-Checked (Join-Path $root 'vcpkg.exe') install --triplet $triplet `
    "--x-manifest-root=$manifest" "--x-install-root=$installRoot" `
    "--overlay-triplets=$(Join-Path $manifest 'triplets')" --clean-after-build

$inst = Join-Path $installRoot $triplet
# Q16, like the macOS leg (the triplet sets it): an 8-bit build changes
# Magick++'s ABI, and nothing else would notice until FPP failed to link.
$qd = Select-String -Path (Join-Path $inst 'include\GraphicsMagick\magick\magick_config.h') -Pattern '^#define QuantumDepth (\d+)'
if (-not $qd -or $qd.Matches[0].Groups[1].Value -ne '16') { throw "build_vcpkg: GraphicsMagick was not built with QuantumDepth 16 ($($qd.Line))" }
Get-ChildItem (Join-Path $inst 'bin') -File | Where-Object { $_.Extension -in '.dll', '.pdb' } |
    ForEach-Object { Copy-Item $_.FullName $FPP_BIN_DIR -Force }
Install-Artifact -Path (Join-Path $inst 'tools\graphicsmagick\bin\gm.exe') -Destination $FPP_BIN_DIR
Get-ChildItem (Join-Path $inst 'lib') -Filter *.lib |
    Where-Object { $_.Name -like 'GraphicsMagick*' -or $_.Name -like 'pthreadVC*' } |
    ForEach-Object { Copy-Item $_.FullName $FPP_LIB_DIR -Force }
Install-Artifact -Path (Join-Path $inst 'include\GraphicsMagick') -Destination $FPP_INC_DIR
foreach ($h in 'pthread.h', 'sched.h', 'semaphore.h', '_ptw32.h') {
    Install-Artifact -Path (Join-Path $inst "include\$h") -Destination $FPP_INC_DIR
}
$pcDir = Join-Path $FPP_LIB_DIR 'pkgconfig'
New-Item -ItemType Directory -Force -Path $pcDir | Out-Null
Get-ChildItem (Join-Path $inst 'lib\pkgconfig') -Filter 'GraphicsMagick*.pc' | ForEach-Object {
    (Get-Content $_.FullName) -replace '^prefix=.*$', 'prefix=${pcfiledir}/../..' |
        Set-Content (Join-Path $pcDir $_.Name)
}
foreach ($l in 'GraphicsMagick++.lib', 'GraphicsMagick.lib', 'pthreadVC3.lib') {
    if (-not (Test-Path (Join-Path $FPP_LIB_DIR $l))) { throw "build_vcpkg: no $l was built" }
}

# A CMake package for PThreads4W that points into the bundle, so
# find_package(PThreads4W) - libmosquitto's lookup - works outside vcpkg (the
# port's own config file only searches vcpkg's install tree).
$cfgDir = Join-Path $FPP_LIB_DIR 'cmake\PThreads4W'
New-Item -ItemType Directory -Force -Path $cfgDir | Out-Null
@'
# PThreads4W, as installed in FPP's Windows dependency bundle.
get_filename_component(_fpp_pt_root "${CMAKE_CURRENT_LIST_DIR}/../../.." ABSOLUTE)
set(PThreads4W_VERSION 3.0.0)
set(PThreads4W_INCLUDE_DIR "${_fpp_pt_root}/include")
set(PThreads4W_LIBRARY "${_fpp_pt_root}/lib/pthreadVC3.lib")
if(NOT TARGET PThreads4W::PThreads4W)
  add_library(PThreads4W::PThreads4W SHARED IMPORTED)
  set_target_properties(PThreads4W::PThreads4W PROPERTIES
    IMPORTED_IMPLIB "${PThreads4W_LIBRARY}"
    IMPORTED_LOCATION "${_fpp_pt_root}/bin/pthreadVC3.dll"
    INTERFACE_INCLUDE_DIRECTORIES "${PThreads4W_INCLUDE_DIR}")
endif()
set(PThreads4W_FOUND TRUE)
'@ | Set-Content (Join-Path $cfgDir 'PThreads4WConfig.cmake')

Write-Host "==> vcpkg ports done (GraphicsMagick $($gmPin.version), PThreads4W)" -ForegroundColor Green
