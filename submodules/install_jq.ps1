# install_jq.ps1 - jq's own Windows build into bin\jq.exe. The macOS leg
# builds submodules\jq at the same tag (JQ_VERSION).

. "$PSScriptRoot\..\env.ps1"

$pin = Read-Pin JQ_VERSION version, windows_sha256
$exe = Get-Pinned -Url "https://github.com/jqlang/jq/releases/download/$($pin.version)/jq-windows-amd64.exe" `
    -File "jq-$($pin.version)-windows-amd64.exe" -Sha256 $pin.windows_sha256
Install-Artifact -Path $exe -Destination $FPP_BIN_DIR -NewName 'jq.exe'
Write-Host "==> jq $($pin.version) done" -ForegroundColor Green
