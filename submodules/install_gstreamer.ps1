# install_gstreamer.ps1 - Windows analog of install_gstreamer.sh.
#
# GStreamer's own MSVC x86_64 package (runtime and development files) into
# gstreamer\ of the bundle. Its installer is run silently into a scratch
# folder and uninstalled again once copied (Install-InnoSetup), so nothing
# stays registered on the machine. The release and its sum are pinned in
# GSTREAMER_VERSION, shared with the macOS leg.

. "$PSScriptRoot\..\env.ps1"

$pin = Read-Pin GSTREAMER_VERSION version, windows_sha256
$file = "gstreamer-1.0-msvc-x86_64-$($pin.version).exe"
$exe = Get-Pinned -Url "https://gstreamer.freedesktop.org/data/pkg/windows/$($pin.version)/msvc/$file" `
    -File $file -Sha256 $pin.windows_sha256

Install-InnoSetup -Installer $exe -Destination $FPP_GST_DIR

foreach ($f in 'bin\gstreamer-1.0-0.dll', 'lib\gstreamer-1.0.lib', 'lib\pkgconfig\gstreamer-1.0.pc',
               'lib\ssl.lib', 'lib\crypto.lib', 'lib\z.lib', 'include\openssl\ssl.h') {
    if (-not (Test-Path (Join-Path $FPP_GST_DIR $f))) { throw "install_gstreamer: the package has no $f" }
}
Write-Host "==> GStreamer $($pin.version) done" -ForegroundColor Green
