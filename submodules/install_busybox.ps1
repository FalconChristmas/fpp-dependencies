# install_busybox.ps1 - busybox-w32 as bin\busybox.exe (BUSYBOX_VERSION), with
# its GPLv2 license and the source of the same build in licenses\busybox\.

. "$PSScriptRoot\..\env.ps1"

$pin = Read-Pin BUSYBOX_VERSION version, windows_sha256, source_sha256
$base = 'https://frippery.org/files/busybox'
$exe = Get-Pinned -Url "$base/busybox-w64u-$($pin.version).exe" -File "busybox-w64u-$($pin.version).exe" -Sha256 $pin.windows_sha256
$src = Get-Pinned -Url "$base/busybox-w32-$($pin.version).tgz" -File "busybox-w32-$($pin.version).tgz" -Sha256 $pin.source_sha256

Install-Artifact -Path $exe -Destination $FPP_BIN_DIR -NewName 'busybox.exe'

$lic = Join-Path $FPP_DEPS_DIR 'licenses\busybox'
Remove-Item -Recurse -Force $lic -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $lic | Out-Null
Copy-Item $src $lic
Invoke-Checked tar -x -f $src -C $lic 'busybox-w32/LICENSE'
Move-Item (Join-Path $lic 'busybox-w32\LICENSE') (Join-Path $lic 'LICENSE')
Remove-Item -Recurse -Force (Join-Path $lic 'busybox-w32')
@"
bin\busybox.exe is busybox-w32 $($pin.version) (64-bit, Unicode build) from
$base/busybox-w64u-$($pin.version).exe
It is licensed under the GNU General Public License version 2 (LICENSE).
Its complete corresponding source is busybox-w32-$($pin.version).tgz in this
folder, also at $base/busybox-w32-$($pin.version).tgz
"@ | Set-Content (Join-Path $lic 'SOURCE.txt')
Write-Host "==> busybox $($pin.version) done" -ForegroundColor Green
