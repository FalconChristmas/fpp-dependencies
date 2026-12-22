# build_mosquitto.ps1 - Windows analog of build_mosquitto.sh.
#
# With its threading support (FPP runs the network loop on a thread of its
# own and calls mosquitto_threaded_set()), which on Windows is PThreads4W,
# from vcpkg (build_vcpkg.ps1 runs first). TLS from GStreamer's OpenSSL.

. "$PSScriptRoot\..\env.ps1"

Install-CMakeProject -Source (Join-Path $PSScriptRoot 'mosquitto') -BuildDir (Join-Path $PSScriptRoot 'mosquitto\build-win') -Options @(
    '-DWITH_BROKER=OFF', '-DWITH_APPS=OFF', '-DWITH_CLIENTS=OFF', '-DWITH_PLUGINS=OFF',
    '-DDOCUMENTATION=OFF', '-DWITH_STATIC_LIBRARIES=OFF', '-DWITH_LIB_CPP=OFF',
    '-DWITH_CJSON=OFF', '-DWITH_TLS=ON', '-DWITH_TLS_PSK=ON', '-DWITH_SRV=OFF', '-DWITH_THREADING=ON',
    "-DOPENSSL_ROOT_DIR=$FPP_GST_DIR")
Write-Host "==> mosquitto done" -ForegroundColor Green
