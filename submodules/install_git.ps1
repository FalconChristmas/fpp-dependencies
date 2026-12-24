# install_git.ps1 - git for Windows in git\ (GIT_VERSION), from Git for
# Windows' MinGit, its package for programs that bring git along.
#
# Only what cloning and updating a plugin takes: git, its http(s) helpers and
# the DLLs those load, about 16 MB of MinGit's 113. The rest is ssh, a credential
# manager with a UI of its own, and scripts.
#
#   git\cmd\git.exe           what goes on the PATH: starts the one below, so
#                             that its DLLs (zlib, zstd) are on nobody's PATH
#   git\ucrt64\bin\           git.exe, git-remote-http(s).exe and their DLLs
#   git\etc\gitconfig         git's system-wide settings, ours

. "$PSScriptRoot\..\env.ps1"

$pin = Read-Pin GIT_VERSION version, windows_release, windows_file, windows_sha256, windows_source_sha256
$repo = 'https://github.com/git-for-windows/git'
$zip = Get-Pinned -Url "$repo/releases/download/$($pin.windows_release)/$($pin.windows_file)" -File $pin.windows_file -Sha256 $pin.windows_sha256
$srcFile = "git-$($pin.windows_release).tar.gz"
$src = Get-Pinned -Url "$repo/archive/refs/tags/$($pin.windows_release).tar.gz" -File $srcFile -Sha256 $pin.windows_source_sha256

$git = Join-Path $FPP_DEPS_DIR 'git'
$lic = Join-Path $FPP_DEPS_DIR 'licenses\git'
$tmp = Join-Path $env:TEMP ("fpp-git-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
try {
    Expand-Archive -Path $zip -DestinationPath $tmp
    foreach ($d in $git, $lic) { Remove-Item -Recurse -Force $d -ErrorAction SilentlyContinue }
    New-Item -ItemType Directory -Force -Path "$git\cmd", "$git\etc", "$git\ucrt64\bin", "$git\ucrt64\share\git-core\templates\info", $lic | Out-Null
    Install-Artifact -Path "$tmp\cmd\git.exe" -Destination "$git\cmd"

    # What the programs load, and what that loads. libcurl-4.dll is named
    # because git looks it up when it runs. It uses Windows' own TLS, and so
    # the certificates Windows trusts.
    $bin = "$tmp\ucrt64\bin"
    $todo = [Collections.Generic.Queue[string]]@('git.exe', 'git-remote-http.exe', 'git-remote-https.exe', 'libcurl-4.dll')
    while ($todo.Count) {
        $name = $todo.Dequeue()
        if (Test-Path "$git\ucrt64\bin\$name") { continue }
        Install-Artifact -Path "$bin\$name" -Destination "$git\ucrt64\bin"
        foreach ($line in (& dumpbin /nologo /dependents "$bin\$name")) {
            if ($line -match '^\s+(\S+\.dll)\s*$') {
                $dll = $Matches[1]
                if (Test-Path "$bin\$dll") { $todo.Enqueue($dll) }
                elseif ($dll -notmatch '^(api-ms-win-|ext-ms-)' -and -not (Test-Path "$env:SystemRoot\System32\$dll")) { throw "$name needs $dll, which MinGit does not have" }
            }
        }
        if ($LASTEXITCODE) { throw "dumpbin could not read $name" }
    }
    Install-Artifact -Path "$tmp\ucrt64\share\git-core\templates\info\exclude" -Destination "$git\ucrt64\share\git-core\templates\info"
    # Not MinGit's settings: those change line endings, which breaks the shell
    # scripts of a plugin, and name the credential manager.
    [IO.File]::WriteAllText("$git\etc\gitconfig", (@(
        '[core]', "`tautocrlf = false", "`tsymlinks = false", "`tlongpaths = true", "`tfscache = true",
        '[http]', "`tsslBackend = schannel", '[color]', "`tui = auto", '') -join "`n"))

    Install-Artifact -Path "$tmp\LICENSE.txt" -Destination $lic
    Copy-Item $src $lic
    $versions = Get-Content "$tmp\etc\package-versions.txt"
    # The package, and the name of its source where that differs.
    $packages = [ordered]@{ 'brotli' = ''; 'curl-winssl' = 'curl'; 'gettext-runtime' = 'gettext'; 'libiconv' = ''; 'libidn2' = ''; 'libpsl' = ''
        'libssh2-wincng' = 'libssh2'; 'libunistring' = ''; 'pcre2' = ''; 'zlib' = ''; 'zstd' = '' }
    $libs = foreach ($p in $packages.Keys) {
        $v = $versions | Where-Object { $_ -match "^mingw-w64-ucrt-x86_64-$p (\S+)$" } | Select-Object -First 1
        if (-not $v) { throw "MinGit's package list has no $p" }
        $source = if ($packages[$p]) { $packages[$p] } else { $p }
        "  mingw-w64-$source-$(($v -split ' ')[1]).src.tar.zst"
        foreach ($n in $p, $source) {
            $from = "$tmp\ucrt64\share\licenses\$n"
            if ((Test-Path $from) -and -not (Test-Path "$lic\$source")) { Copy-Item $from "$lic\$source" -Recurse -Force }
        }
    }
    @"
git\ holds git $($pin.version) from Git for Windows, unmodified, taken from
$repo/releases/download/$($pin.windows_release)/$($pin.windows_file)
It is licensed under the GNU General Public License version 2 (LICENSE.txt).
Its complete source is $srcFile in this folder.

The DLLs beside git.exe are MSYS2's builds, under licenses of their own
(libiconv, libintl, libidn2 and libunistring under the GNU Lesser General Public
License). The source of each, with its build script, is at
https://repo.msys2.org/mingw/sources/ :
$($libs -join "`r`n")
"@ | Set-Content (Join-Path $lic 'SOURCE.txt')
} finally { Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue }
Write-Host "==> git $($pin.version) done" -ForegroundColor Green
