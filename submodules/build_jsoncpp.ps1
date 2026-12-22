# build_jsoncpp.ps1 - Windows analog of build_jsoncpp.sh.
#
# A DLL: libfpp and the output plugins pass Json::Value between them. Code
# using it must define JSON_DLL (dllimport for jsoncpp's static data), which
# jsoncpp.pc's Cflags carry.

. "$PSScriptRoot\..\env.ps1"

Install-CMakeProject -Source (Join-Path $PSScriptRoot 'jsoncpp') -BuildDir (Join-Path $PSScriptRoot 'jsoncpp\build-win') -Options @(
    '-DJSONCPP_WITH_TESTS=OFF', '-DJSONCPP_WITH_POST_BUILD_UNITTEST=OFF',
    '-DJSONCPP_WITH_PKGCONFIG_SUPPORT=ON', '-DJSONCPP_WITH_CMAKE_PACKAGE=ON',
    '-DBUILD_STATIC_LIBS=OFF', '-DBUILD_OBJECT_LIBS=OFF')
$pc = Join-Path $FPP_LIB_DIR 'pkgconfig\jsoncpp.pc'
(Get-Content $pc) -replace '^(Cflags:.*)$', '$1 -DJSON_DLL' | Set-Content $pc
Write-Host "==> jsoncpp done" -ForegroundColor Green
