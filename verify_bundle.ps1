<#
verify_bundle.ps1 - Windows analog of verify_bundle.sh: prove the bundle is
USABLE, not just built.

Copies the bundle to a different path (so nothing can lean on the build
folder) and there:
  1. checks every DLL and EXE is x64 and that each DLL it imports is in the
     bundle or part of Windows / the VC++ runtime;
  2. runs php (with every extension FPP needs enabled), php-cgi, jq and gm;
  3. compiles, links and runs a program that uses every library.
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Bundle)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\env.ps1"

$failures = New-Object System.Collections.Generic.List[string]
$reloc = Join-Path $env:TEMP ("fpp-bundle-verify-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
Write-Host "    copying the bundle to $reloc" -ForegroundColor DarkGray
New-Item -ItemType Directory -Force -Path $reloc | Out-Null
foreach ($d in 'bin', 'lib', 'include', 'gstreamer', 'php', 'git', 'licenses') {
    $src = Join-Path $Bundle $d
    if (-not (Test-Path $src)) { $failures.Add("the bundle has no $d\"); continue }
    & robocopy $src (Join-Path $reloc $d) /E /NFL /NDL /NJH /NJS /NP | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "copying $d failed (robocopy $LASTEXITCODE)" }
}
$gst = Join-Path $reloc 'gstreamer'

try {
    # --- 1. architecture and imports ---------------------------------------
    Write-Host "==> Checking DLLs and programs" -ForegroundColor Cyan
    $dirs = @((Join-Path $reloc 'bin'), (Join-Path $gst 'bin'), (Join-Path $reloc 'php'), (Join-Path $reloc 'php\ext'))
    $present = @{}
    foreach ($d in $dirs) { Get-ChildItem $d -Filter *.dll -ErrorAction SilentlyContinue | ForEach-Object { $present[$_.Name.ToLower()] = 1 } }
    $sys32 = Join-Path $env:SystemRoot 'System32'
    $checked = 0
    foreach ($f in Get-ChildItem (Join-Path $reloc 'bin') -File | Where-Object { $_.Extension -in '.dll', '.exe' }) {
        $hdr = & dumpbin /nologo /headers $f.FullName | Select-String 'machine \((x64|x86|ARM64)\)' | Select-Object -First 1
        if (-not $hdr -or $hdr.Matches[0].Groups[1].Value -ne 'x64') { $failures.Add("$($f.Name) is not x64"); continue }
        # @(): with one import this is otherwise a string, and -match on a
        # string returns a boolean instead of filtering.
        $deps = @(& dumpbin /nologo /dependents $f.FullName | Where-Object { $_ -match '^\s+\S+\.(dll|DLL)\s*$' } | ForEach-Object { $_.Trim() })
        foreach ($dep in $deps) {
            $l = $dep.ToLower()
            if ($present[$l] -or (Test-Path (Join-Path $sys32 $dep)) -or $l -like 'api-ms-win-*' -or $l -like 'ext-ms-*') { continue }
            $failures.Add("$($f.Name) imports $dep, which is neither in the bundle nor in Windows")
        }
        # A DLL built against the static CRT carries its own copy of the C
        # runtime: heap and FILE* handed across it break.
        if ($f.Extension -eq '.dll' -and @($deps -match '^(vcruntime140|ucrtbase|api-ms-win-crt-)').Count -eq 0) {
            $failures.Add("$($f.Name) does not import the dynamic CRT (built /MT?)")
        }
        $checked++
    }
    Write-Host "    $checked files checked" -ForegroundColor DarkGray

    # --- 2. programs ---------------------------------------------------------
    Write-Host "==> Running the programs" -ForegroundColor Cyan
    $php = Join-Path $reloc 'php'
    $ini = Join-Path $reloc 'php-verify.ini'
    $exts = 'curl', 'fileinfo', 'mbstring', 'openssl', 'sockets', 'zip'
    (@("extension_dir=`"$php\ext`"", 'zend_extension=opcache') + ($exts | ForEach-Object { "extension=$_" })) |
        Set-Content $ini
    $mods = & (Join-Path $php 'php.exe') -c $ini -m 2>&1
    $need = 'Core', 'ctype', 'curl', 'date', 'dom', 'fileinfo', 'filter', 'hash', 'iconv', 'json', 'libxml', 'mbstring',
            'openssl', 'pcre', 'Phar', 'session', 'SimpleXML', 'sockets', 'tokenizer', 'xml', 'xmlreader',
            'xmlwriter', 'zip', 'zlib', 'bcmath', 'Zend OPcache'
    $missing = $need | Where-Object { $mods -notcontains $_ }
    if ($missing) { $failures.Add("php is missing: $($missing -join ', ')") }
    $phpVer = (& (Join-Path $php 'php.exe') -r 'echo PHP_VERSION;')
    $cgi = & (Join-Path $php 'php-cgi.exe') -v 2>&1 | Select-Object -First 1
    if ($cgi -notmatch '^PHP .*\(cgi-fcgi\)') { $failures.Add("php-cgi -v printed: $cgi") }
    $env:PATH = (Join-Path $reloc 'bin') + ';' + (Join-Path $gst 'bin') + ';' + $env:PATH
    $jq = '{"a":[1,2]}' | & (Join-Path $reloc 'bin\jq.exe') -c '.a | length'
    if ($jq -ne '2') { $failures.Add("jq printed '$jq'") }
    $jqVer = & (Join-Path $reloc 'bin\jq.exe') --version
    $gm = & (Join-Path $reloc 'bin\gm.exe') version 2>&1 | Select-Object -First 1
    if ($gm -notmatch '^GraphicsMagick (\S+)') { $failures.Add("gm version printed: $gm") } else { $gmVer = $Matches[1] }
    # git as FPP uses it for plugins: files come back with their line endings,
    # and the https helper runs (cloning from a folder instead would need sh):
    # it must get as far as finding nobody there.
    $g = Join-Path $reloc 'git\cmd\git.exe'
    $who = '-c', 'user.name=t', '-c', 'user.email=t@example.com'
    $prevEAP = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    & $g init -q "$reloc\repo" 2>&1 | Out-Null
    [IO.File]::WriteAllText("$reloc\repo\f", "one`ntwo`n")
    & $g -C "$reloc\repo" add f 2>&1 | Out-Null
    & $g -C "$reloc\repo" @who commit -q -m first 2>&1 | Out-Null
    Remove-Item "$reloc\repo\f"
    & $g -C "$reloc\repo" checkout -q HEAD -- f 2>&1 | Out-Null
    $https = "$(& $g ls-remote https://127.0.0.1:1/x.git 2>&1)"
    $ErrorActionPreference = $prevEAP
    if (-not (Test-Path "$reloc\repo\f") -or [IO.File]::ReadAllText("$reloc\repo\f") -ne "one`ntwo`n") { $failures.Add('git did not give a file back as it was') }
    if ($https -notmatch 'connect') { $failures.Add("git's https helper said '$https'") }
    foreach ($f in 'LICENSE.txt', 'SOURCE.txt') { if (-not (Test-Path (Join-Path $reloc "licenses\git\$f"))) { $failures.Add("licenses\git\$f is missing") } }

    # busybox as FPP uses it: sh -c running a pipeline of its own applets.
    # No double quotes inside the argument: PowerShell 5.1 drops them when it
    # builds a native command line.
    $ErrorActionPreference = 'Continue'
    $bb = & (Join-Path $reloc 'bin\busybox.exe') sh -c 'seq 3 | wc -l' 2>&1
    $ErrorActionPreference = 'Stop'
    if ("$bb".Trim() -ne '3') { $failures.Add("busybox sh -c printed '$bb'") }
    foreach ($f in 'LICENSE', 'SOURCE.txt') {
        if (-not (Test-Path (Join-Path $reloc "licenses\busybox\$f"))) { $failures.Add("licenses\busybox\$f is missing") }
    }
    if (-not (Get-ChildItem (Join-Path $reloc 'licenses\busybox') -Filter 'busybox-w32-*.tgz')) { $failures.Add("busybox's source is missing") }
    # ffmpeg/ffprobe as FPP's pages use them: decode a file, measure its
    # loudness with ebur128 (Normalize), and probe it as JSON.
    $tone = Join-Path $reloc 'tone.m4a'
    $ErrorActionPreference = 'Continue'
    & (Join-Path $reloc 'bin\ffmpeg.exe') -v error -f lavfi -i sine=frequency=440:duration=2 -c:a aac -y $tone 2>&1 | Out-Null
    $loud = & (Join-Path $reloc 'bin\ffmpeg.exe') -hide_banner -nostats -i $tone -af ebur128 -f null - 2>&1 | Out-String
    $probe = & (Join-Path $reloc 'bin\ffprobe.exe') -v error -print_format json -show_format -show_streams $tone 2>&1 | Out-String
    $ErrorActionPreference = 'Stop'
    if ($loud -notmatch 'Integrated loudness') { $failures.Add("ffmpeg could not measure loudness with ebur128") }
    if ($probe -notmatch '"codec_name": "aac"') { $failures.Add("ffprobe could not probe the test file as JSON") }
    foreach ($f in 'LICENSE.txt', 'SOURCE.txt') {
        if (-not (Test-Path (Join-Path $reloc "licenses\ffmpeg\$f"))) { $failures.Add("licenses\ffmpeg\$f is missing") }
    }
    Write-Host "    php $phpVer, $jqVer, GraphicsMagick $gmVer, busybox sh OK, ffmpeg/ffprobe OK" -ForegroundColor DarkGray

    # --- 3. a program that uses every library ------------------------------
    Write-Host "==> Linking and running a program that uses every library" -ForegroundColor Cyan
    $src = Join-Path $reloc 'smoke.cpp'
    @'
// libusb.h includes the old <winsock.h>, which breaks any later
// <winsock2.h>/<ws2tcpip.h> (drogon, c-ares, GLib); <winsock2.h> first makes
// it a no-op. FPP's own sources need the same order.
#include <winsock2.h>
#include <json/json.h>
#include <zstd.h>
#include <mosquitto.h>
#include <libusb-1.0/libusb.h>
#include <ares.h>
#include <brotli/encode.h>
#include <drogon/drogon.h>
#include <Magick++.h>
#include <gst/gst.h>
#include <pthread.h>
#include <cstdio>
#include <cstring>
#include <string>

int main(int argc, char** argv) {
    Json::Value v;
    Json::Reader r;
    if (!r.parse("{\"a\": 1}", v) || v["a"].asInt() != 1) { printf("jsoncpp\n"); return 1; }

    const char* text = "the quick brown fox the quick brown fox";
    char packed[256], unpacked[256];
    size_t n = ZSTD_compress(packed, sizeof packed, text, strlen(text), 3);
    size_t m = ZSTD_decompress(unpacked, sizeof unpacked, packed, n);
    if (ZSTD_isError(n) || m != strlen(text) || memcmp(unpacked, text, m)) { printf("zstd\n"); return 1; }

    if (mosquitto_lib_init() != MOSQ_ERR_SUCCESS) { printf("mosquitto\n"); return 1; }
    struct mosquitto* mosq = mosquitto_new("verify", true, nullptr);
    if (!mosq || mosquitto_threaded_set(mosq, true) != MOSQ_ERR_SUCCESS) { printf("mosquitto threading\n"); return 1; }
    mosquitto_destroy(mosq);
    mosquitto_lib_cleanup();
    libusb_context* usb = nullptr;
    if (libusb_init(&usb) != 0) { printf("libusb\n"); return 1; }
    libusb_exit(usb);
    if (ares_library_init(ARES_LIB_INIT_ALL) != ARES_SUCCESS) { printf("c-ares\n"); return 1; }
    ares_library_cleanup();
    if (BrotliEncoderVersion() == 0) { printf("brotli\n"); return 1; }
    auto resp = drogon::HttpResponse::newHttpResponse();
    resp->setBody("ok");
    if (std::string(resp->body()) != "ok") { printf("drogon\n"); return 1; }

    // 16-bit quanta on both platforms (and Debian's -q16 packages): the
    // Color(Quantum, ...) constructor FPP links depends on it.
    static_assert(QuantumDepth == 16, "GraphicsMagick must be built Q16");
    Magick::InitializeMagick(argv[0]);
    Magick::Image img(Magick::Geometry(4, 4), Magick::Color(MaxRGB, 0, 0));
    Magick::Blob blob;
    img.magick("PNG");
    img.write(&blob);
    Magick::Image back(blob);
    if (back.columns() != 4) { printf("GraphicsMagick\n"); return 1; }

    gst_init(&argc, &argv);
    for (const char* e : {"playbin", "wasapi2sink", "avdec_aac", "d3d11videosink", "rtspsrc"}) {
        GstElementFactory* f = gst_element_factory_find(e);
        if (!f) { printf("GStreamer: no %s\n", e); return 1; }
        gst_object_unref(f);
    }
    printf("all libraries OK\n");
    return 0;
}
'@ | Set-Content $src
    $inc = @("/I$reloc\include", "/I$reloc\include\GraphicsMagick", "/I$gst\include\gstreamer-1.0",
             "/I$gst\include\glib-2.0", "/I$gst\lib\glib-2.0\include", "/I$gst\include")
    $libs = 'jsoncpp.lib', 'zstd.lib', 'mosquitto.lib', 'libusb-1.0.lib', 'cares.lib', 'brotlienc.lib', 'drogon.lib',
            'trantor.lib', 'GraphicsMagick++.lib', 'GraphicsMagick.lib', 'pthreadVC3.lib', 'gstreamer-1.0.lib',
            'gobject-2.0.lib', 'glib-2.0.lib', 'ws2_32.lib', 'rpcrt4.lib'
    $exe = Join-Path $reloc 'smoke.exe'
    Push-Location $reloc
    try {
        $cl = & cl.exe /nologo /std:c++20 /EHsc /MD /O2 /utf-8 /DJSON_DLL /DNOMINMAX /DWIN32_LEAN_AND_MEAN /D_CRT_SECURE_NO_WARNINGS @inc $src `
            /Fe:$exe /link "/LIBPATH:$reloc\lib" "/LIBPATH:$gst\lib" @libs 2>&1
        if ($LASTEXITCODE -ne 0) {
            $failures.Add("smoke test does not build")
            $cl | Select-Object -Last 25 | ForEach-Object { Write-Host "      $_" }
        } else {
            $env:GST_PLUGIN_SYSTEM_PATH_1_0 = Join-Path $gst 'lib\gstreamer-1.0'
            $env:GST_PLUGIN_SCANNER_1_0 = Join-Path $gst 'libexec\gstreamer-1.0\gst-plugin-scanner.exe'
            $env:GST_REGISTRY_1_0 = Join-Path $reloc 'registry.bin'
            $out = & $exe 2>&1
            if ($LASTEXITCODE -eq 0 -and ($out -contains 'all libraries OK')) {
                Write-Host "    x64: all libraries OK" -ForegroundColor DarkGray
            } else {
                $failures.Add("smoke test (exit $LASTEXITCODE)")
                $out | ForEach-Object { Write-Host "      $_" }
            }
        }
    } finally { Pop-Location }
} catch {
    # Any error that ends the checks early (a missing program is one) must
    # fail the verification, not skip the rest of it.
    $failures.Add("verification stopped: $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))")
} finally {
    Remove-Item -Recurse -Force $reloc -ErrorAction SilentlyContinue
}

if ($failures.Count) {
    $failures | ForEach-Object { Write-Host "    FAILED: $_" -ForegroundColor Red }
    throw "verify_bundle: $($failures.Count) problem(s)"
}
Write-Host "==> The bundle is usable." -ForegroundColor Green
