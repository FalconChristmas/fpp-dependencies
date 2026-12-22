# build_drogon.ps1 - Windows analog of build_drogon.sh: trantor, then drogon,
# from FalconChristmas/drogon's fpp branch, with GStreamer's OpenSSL and zlib.

. "$PSScriptRoot\..\env.ps1"

if (-not (Test-Path (Join-Path $PSScriptRoot 'drogon\trantor\CMakeLists.txt'))) {
    Push-Location (Join-Path $PSScriptRoot 'drogon')
    try { Invoke-Checked git submodule update --init --depth 1 } finally { Pop-Location }
}

Install-CMakeProject -Source (Join-Path $PSScriptRoot 'drogon\trantor') -BuildDir (Join-Path $PSScriptRoot 'drogon\trantor\build-win') -Options @(
    '-DBUILD_C-ARES=ON', '-DTRANTOR_USE_TLS=openssl', "-DOPENSSL_ROOT_DIR=$FPP_GST_DIR")
Install-CMakeProject -Source (Join-Path $PSScriptRoot 'drogon') -BuildDir (Join-Path $PSScriptRoot 'drogon\build-win') -Options @(
    '-DUSE_SUBMODULE=OFF', '-DBUILD_CTL=OFF', '-DBUILD_EXAMPLES=OFF', '-DBUILD_ORM=ON', '-DBUILD_REDIS=OFF',
    '-DBUILD_POSTGRESQL=OFF', '-DBUILD_MYSQL=OFF', '-DBUILD_SQLITE=OFF', '-DBUILD_YAML_CONFIG=OFF',
    '-DBUILD_BROTLI=ON', "-DOPENSSL_ROOT_DIR=$FPP_GST_DIR", "-DZLIB_ROOT=$FPP_GST_DIR")
Write-Host "==> drogon done" -ForegroundColor Green
