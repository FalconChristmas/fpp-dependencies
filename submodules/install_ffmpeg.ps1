# install_ffmpeg.ps1 - Windows analog of build_ffmpeg.sh: ffmpeg.exe and
# ffprobe.exe with their DLLs in bin\, from BtbN/FFmpeg-Builds' LGPL shared
# build of the commit FFMPEG_VERSION pins (building FFmpeg with MSVC needs
# msys2; xLights-dependencies takes the same builds). Their DLL names
# (avcodec-62.dll, ...) differ from GStreamer's FFmpeg (avcodec-61.dll, in
# gstreamer\bin), so the two never meet. licenses\ffmpeg\ gets BtbN's
# LICENSE.txt and the source of the commit, from submodules\ffmpeg.

. "$PSScriptRoot\..\env.ps1"

$pin = Read-Pin FFMPEG_VERSION version, release, windows_sha256
if ($pin.version -notmatch '^n(\d+)\.(\d+)') { throw "FFMPEG_VERSION: can't read the release series from $($pin.version)" }
$series = "$($Matches[1]).$($Matches[2])"
$file = "ffmpeg-$($pin.version)-win64-lgpl-shared-$series.zip"
$zip = Get-Pinned -Url "https://github.com/BtbN/FFmpeg-Builds/releases/download/$($pin.release)/$file" `
    -File $file -Sha256 $pin.windows_sha256

$tmp = Join-Path $env:TEMP ("fpp-ffmpeg-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
try {
    Expand-Archive -Path $zip -DestinationPath $tmp
    $top = Join-Path $tmp ([IO.Path]::GetFileNameWithoutExtension($file))
    foreach ($exe in 'ffmpeg.exe', 'ffprobe.exe') { Install-Artifact -Path (Join-Path $top "bin\$exe") -Destination $FPP_BIN_DIR }
    Get-ChildItem (Join-Path $top 'bin') -Filter *.dll | ForEach-Object { Copy-Item $_.FullName $FPP_BIN_DIR -Force }

    $lic = Join-Path $FPP_DEPS_DIR 'licenses\ffmpeg'
    Remove-Item -Recurse -Force $lic -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Force -Path $lic | Out-Null
    Install-Artifact -Path (Join-Path $top 'LICENSE.txt') -Destination $lic
} finally { Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue }

# The source of the pinned commit, from the submodule (build_windows.ps1
# checks it out, shallow, and checks it is that commit).
$src = Join-Path $PSScriptRoot 'ffmpeg'
$commit = (& git -C $src rev-parse HEAD).Trim()
if (-not $commit.StartsWith(($pin.version -replace '^.*-g', ''))) { throw "submodules\ffmpeg is at $commit, FFMPEG_VERSION says $($pin.version)" }
Invoke-Checked git -C $src archive --format=tar.gz "--prefix=ffmpeg-$($pin.version)/" -o (Join-Path $lic "ffmpeg-$($pin.version).tar.gz") HEAD
@"
bin\ffmpeg.exe, bin\ffprobe.exe and the FFmpeg DLLs beside them (avcodec-62.dll,
avformat-62.dll, ...) are FFmpeg $($pin.version), LGPL build, from
https://github.com/BtbN/FFmpeg-Builds/releases/tag/$($pin.release) ($file).
FFmpeg is licensed under the GNU Lesser General Public License version 2.1 or
later; LICENSE.txt is that build's license notice, covering FFmpeg and the
libraries it includes. FFmpeg's source for this commit is
ffmpeg-$($pin.version).tar.gz in this folder, also at
https://github.com/FFmpeg/FFmpeg/commit/$commit
The build scripts for the included libraries are at https://github.com/BtbN/FFmpeg-Builds
"@ | Set-Content (Join-Path $lic 'SOURCE.txt')
Write-Host "==> ffmpeg $($pin.version) done" -ForegroundColor Green
