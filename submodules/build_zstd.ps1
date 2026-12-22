# build_zstd.ps1 - Windows analog of build_zstd.sh.

. "$PSScriptRoot\..\env.ps1"

Install-CMakeProject -Source (Join-Path $PSScriptRoot 'zstd\build\cmake') -BuildDir (Join-Path $PSScriptRoot 'zstd\build-win') -Options @(
    '-DZSTD_BUILD_SHARED=ON', '-DZSTD_BUILD_STATIC=OFF', '-DZSTD_BUILD_PROGRAMS=OFF',
    '-DZSTD_BUILD_TESTS=OFF', '-DZSTD_MULTITHREAD_SUPPORT=ON', '-DZSTD_LEGACY_SUPPORT=OFF')
Write-Host "==> zstd done" -ForegroundColor Green
