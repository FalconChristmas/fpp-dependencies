# build_cares.ps1 - Windows analog of build_cares.sh.

. "$PSScriptRoot\..\env.ps1"

Install-CMakeProject -Source (Join-Path $PSScriptRoot 'c-ares') -BuildDir (Join-Path $PSScriptRoot 'c-ares\build-win') -Options @(
    '-DCARES_SHARED=ON', '-DCARES_STATIC=OFF', '-DCARES_BUILD_TOOLS=OFF', '-DCARES_BUILD_TESTS=OFF')
Write-Host "==> c-ares done" -ForegroundColor Green
