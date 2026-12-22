# build_libusb.ps1 - Windows analog of build_libusb.sh: libusb's own Visual
# Studio project for the DLL, built with this Visual Studio's toolset.

. "$PSScriptRoot\..\env.ps1"

$src = Join-Path $PSScriptRoot 'libusb'
$proj = Join-Path $src 'msvc\libusb_dll.vcxproj'
if (-not (Test-Path $proj)) { throw "build_libusb: $proj not found" }
$out = Join-Path $src 'build-win'
Remove-Item -Recurse -Force $out -ErrorAction SilentlyContinue
# The toolset this Visual Studio has (v145 for VS 2026), not the one the
# project names.
$toolset = 'v' + ($env:VCToolsVersion -replace '^(\d+)\.(\d).*', '$1$2')
# The project builds with /WX, so a warning a newer MSVC adds (C5287 on
# mixed enum types in windows_winusb.c) fails the build. cl appends _CL_ to
# its command line, so /WX- here wins over the project's /WX.
$env:_CL_ = '/WX-'
Invoke-Checked $FPP_MSBUILD $proj /m /nologo /p:Configuration=Release /p:Platform=x64 `
    "/p:PlatformToolset=$toolset" "/p:OutDir=$out\" "/p:IntDir=$out\obj\"
Install-Artifact -Path (Join-Path $out 'libusb-1.0.dll') -Destination $FPP_BIN_DIR
Install-Artifact -Path (Join-Path $out 'libusb-1.0.pdb') -Destination $FPP_BIN_DIR
Install-Artifact -Path (Join-Path $out 'libusb-1.0.lib') -Destination $FPP_LIB_DIR
Install-Artifact -Path (Join-Path $src 'libusb\libusb.h') -Destination (Join-Path $FPP_INC_DIR 'libusb-1.0')
# The same pkg-config description the macOS build installs.
$pcDir = Join-Path $FPP_LIB_DIR 'pkgconfig'
New-Item -ItemType Directory -Force -Path $pcDir | Out-Null
$ver = (Select-String -Path (Join-Path $src 'libusb\version.h') -Pattern '#define LIBUSB_(MAJOR|MINOR|MICRO) (\d+)' |
        ForEach-Object { $_.Matches[0].Groups[2].Value }) -join '.'
@"
prefix=`${pcfiledir}/../..
libdir=`${prefix}/lib
includedir=`${prefix}/include

Name: libusb-1.0
Description: C API for USB device access from Linux, Mac OS X, Windows, OpenBSD/NetBSD and Solaris userspace
Version: $ver
Libs: -L`${libdir} -llibusb-1.0
Cflags: -I`${includedir}/libusb-1.0
"@ | Set-Content (Join-Path $pcDir 'libusb-1.0.pc')
Remove-Item -Recurse -Force $out
Write-Host "==> libusb $ver done" -ForegroundColor Green
