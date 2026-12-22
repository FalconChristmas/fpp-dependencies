# build_brotli.ps1 - Windows analog of build_brotli.sh.

. "$PSScriptRoot\..\env.ps1"

Install-CMakeProject -Source (Join-Path $PSScriptRoot 'brotli') -BuildDir (Join-Path $PSScriptRoot 'brotli\build-win') -Options @(
    '-DBROTLI_DISABLE_TESTS=ON')
Write-Host "==> brotli done" -ForegroundColor Green
