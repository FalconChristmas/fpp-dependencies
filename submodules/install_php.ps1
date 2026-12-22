# install_php.ps1 - PHP's own Windows build (non-thread-safe, x64, vs17) into
# php\ of the bundle. The macOS leg builds the same release from source;
# PHP_VERSION pins both. On Windows, FPP's front door runs php-cgi.exe as its
# FastCGI server (php-fpm is Unix-only).

. "$PSScriptRoot\..\env.ps1"

$pin = Read-Pin PHP_VERSION version, windows_sha256
$file = "php-$($pin.version)-nts-Win32-vs17-x64.zip"
# The newest release is under releases/; older ones move to releases/archives/.
$zip = $null
foreach ($base in 'https://windows.php.net/downloads/releases', 'https://windows.php.net/downloads/releases/archives') {
    try { $zip = Get-Pinned -Url "$base/$file" -File $file -Sha256 $pin.windows_sha256; break }
    catch { Write-Host "    not at $base" -ForegroundColor DarkGray }
}
if (-not $zip) { throw "install_php: $file not found on windows.php.net" }

Remove-Item -Recurse -Force $FPP_PHP_DIR -ErrorAction SilentlyContinue
Expand-Archive -Path $zip -DestinationPath $FPP_PHP_DIR
foreach ($f in 'php.exe', 'php-cgi.exe', 'php.ini-production', 'ext\php_curl.dll', 'ext\php_openssl.dll',
               'ext\php_mbstring.dll', 'ext\php_sockets.dll', 'ext\php_zip.dll', 'ext\php_opcache.dll') {
    if (-not (Test-Path (Join-Path $FPP_PHP_DIR $f))) { throw "install_php: the zip has no $f" }
}
Write-Host "==> PHP $($pin.version) done" -ForegroundColor Green
