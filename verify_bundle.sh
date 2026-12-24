#!/bin/bash
#
# verify_bundle.sh - prove the macOS bundle is USABLE, not just built.
#
# A bundle inspected where it was built can't fail the check that matters
# (paths into the build folder), so everything runs against a COPY at a
# different path:
#   1. every Mach-O file in bin/ and lib/ has both architectures, needs no
#      newer macOS than the bundle's target, and loads only @rpath/system
#      libraries;
#   2. no .pc file or *-config script names the build folder;
#   3. the programs (php, php-fpm, jq, gm) run, on both architectures, and
#      PHP has every extension FPP's pages use;
#   4. a program using every library links against the copy and runs, on
#      both architectures.
#
# Usage: verify_bundle.sh [<bundle-root>]   (default: this repo)
set -u

SRC="${1:-$( cd -- "$( dirname -- "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )}"
. "${SRC}/env.sh"
RELOC="${TMPDIR:-/tmp}"
RELOC="${RELOC%/}/fpp-bundle-verify.$$"
FAILURES=()

cleanup() { rm -rf "${RELOC}"; }
trap cleanup EXIT

echo "==> Relocating bundle for verification"
echo "    from: ${SRC}"
echo "    to:   ${RELOC}"
mkdir -p "${RELOC}"
for d in lib include bin libexec share GStreamer.framework; do
    # -c: an APFS clone, so the copy of GStreamer costs no time or space.
    [ -e "${SRC}/${d}" ] && cp -Rc "${SRC}/${d}" "${RELOC}/"
done
GST="${RELOC}/GStreamer.framework/Versions/1.0"

# ---------------------------------------------------------------------------
echo "==> Checking Mach-O architectures, minimum macOS and load paths"
BAD=0
minos() {   # minos FILE ARCH: the minimum macOS, from either load command
    (otool -arch "$2" -l "$1" 2> /dev/null || true) |
        awk '/LC_BUILD_VERSION/ { b = 1 } /LC_VERSION_MIN_MACOSX/ { v = 1 }
             b && $1 == "minos" && m == "" { m = $2 } v && $1 == "version" && m == "" { m = $2 }
             END { print m }'
}
while IFS= read -r f; do
    [ -n "${f}" ] || continue
    for a in ${FPP_ARCHS}; do
        m=$(minos "${f}" "${a}")
        if [ -z "${m}" ]; then
            echo "    NO ${a}: ${f#${RELOC}/}"
            BAD=$((BAD + 1))
        elif [ "$(printf '%s\n%s\n' "${m}" "${MACOSX_DEPLOYMENT_TARGET}" | sort -V | tail -1)" != "${MACOSX_DEPLOYMENT_TARGET}" ]; then
            echo "    NEEDS macOS ${m} (${a}): ${f#${RELOC}/}"
            BAD=$((BAD + 1))
        fi
    done
    while IFS= read -r p; do
        case "${p}" in
            @rpath/*|@loader_path/*|@executable_path/*|/usr/lib/*|/System/*) ;;
            *) echo "    NOT RELOCATABLE: ${f#${RELOC}/} -> ${p}"; BAD=$((BAD + 1)) ;;
        esac
    done < <( { otool -arch arm64 -D "${f}"; otool -arch arm64 -L "${f}"; } 2> /dev/null |
              grep -v ':$' | awk '{ print $1 }' | sort -u )
done < <(find "${RELOC}/bin" "${RELOC}/lib" -type f -print0 | xargs -0 file | awk -F: '/Mach-O/ && !/ \(for architecture / { print $1 }')
if [ "${BAD}" -gt 0 ]; then
    FAILURES+=("${BAD} Mach-O problem(s)")
else
    echo "    OK"
fi

# ---------------------------------------------------------------------------
echo "==> Checking text files for the build folder"
BAD=0
while IFS= read -r f; do
    if grep -qE "(/Users/runner/|${SRC})" "${f}"; then
        echo "    EMBEDS BUILD PATH: ${f#${RELOC}/}"
        BAD=$((BAD + 1))
    fi
done < <(find "${RELOC}/lib" "${RELOC}/bin" \( -name '*.pc' -o -name '*-config' \) -type f)
# What the *-config scripts print must be the bundle's real folder (a variable
# left in single quotes prints as '${fpp_deps_root}', not a path).
for f in "${RELOC}"/bin/*-config; do
    out=$("${f}" --prefix --cppflags --ldflags --libs 2>&1)
    if [[ "${out}" == *'$'* ]] || [[ "${out}" != *"-L${RELOC}/lib"* ]]; then
        echo "    WRONG OUTPUT: ${f#${RELOC}/}: ${out%%$'\n'*}"
        BAD=$((BAD + 1))
    fi
done
[ "${BAD}" -gt 0 ] && FAILURES+=("${BAD} file(s) naming the build folder or printing no real path") || echo "    OK"

# ---------------------------------------------------------------------------
echo "==> Running the programs"
PHP_MODULES="ctype curl dom fileinfo filter iconv json libxml mbstring openssl pcntl phar posix
    session simplexml sockets tokenizer xml xmlreader xmlwriter zip zlib bcmath"
for a in ${FPP_ARCHS}; do
    out=$(arch -"${a}" "${RELOC}/bin/php" -d "zend_extension=${RELOC}/lib/php/extensions/opcache.so" -m 2>&1)
    for m in ${PHP_MODULES} "Zend OPcache"; do
        if ! printf '%s\n' "${out}" | grep -qix "${m}"; then
            echo "    php (${a}) lacks ${m}"
            FAILURES+=("php ${a}: ${m}")
        fi
    done
    for c in "bin/php-fpm -v" "bin/jq --version" "bin/gm version" "bin/ffmpeg -version" "bin/ffprobe -version"; do
        if ! arch -"${a}" "${RELOC}"/${c} > /dev/null 2>&1; then
            echo "    FAILED (${a}): ${c}"
            FAILURES+=("${c} ${a}")
        fi
    done
    # ffmpeg/ffprobe as FPP's pages use them: decode a file, measure its
    # loudness with ebur128 (Normalize), and probe it as JSON.
    tone="${RELOC}/tone-${a}.m4a"
    if ! arch -"${a}" "${RELOC}/bin/ffmpeg" -v error -f lavfi -i "sine=frequency=440:duration=2" -c:a aac -y "${tone}" ||
       ! arch -"${a}" "${RELOC}/bin/ffmpeg" -hide_banner -nostats -i "${tone}" -af ebur128 -f null - 2>&1 | grep -q "Integrated loudness" ||
       ! arch -"${a}" "${RELOC}/bin/ffprobe" -v error -print_format json -show_format -show_streams "${tone}" | grep -q '"codec_name": "aac"'; then
        echo "    FAILED (${a}): ffmpeg encode / ebur128 / ffprobe json"
        FAILURES+=("ffmpeg ${a}")
    fi
    # git as FPP uses it for plugins, with no other git to help: a clone, and
    # its https helper, which must get as far as finding nobody there.
    g=(env -i "HOME=${RELOC}/home-${a}" PATH=/usr/bin:/bin GIT_CONFIG_NOSYSTEM=1 arch -"${a}" "${RELOC}/bin/git"
       -c user.name=t -c user.email=t@example.com -c init.defaultBranch=main)
    mkdir -p "${RELOC}/home-${a}"
    if ! { "${g[@]}" init -q "${RELOC}/repo-${a}" && echo hello > "${RELOC}/repo-${a}/f" &&
           "${g[@]}" -C "${RELOC}/repo-${a}" add f && "${g[@]}" -C "${RELOC}/repo-${a}" commit -q -m first &&
           "${g[@]}" clone -q "file://${RELOC}/repo-${a}" "${RELOC}/clone-${a}" &&
           [ "$(cat "${RELOC}/clone-${a}/f")" = hello ]; } ||
       ! "${g[@]}" ls-remote https://127.0.0.1:1/x.git 2>&1 | grep -qi "connect"; then
        echo "    FAILED (${a}): git clone / https"
        FAILURES+=("git ${a}")
    fi
    echo "    ${a}: $(arch -"${a}" "${RELOC}/bin/php" -r 'echo PHP_VERSION;'), $(arch -"${a}" "${RELOC}/bin/jq" --version), $(arch -"${a}" "${RELOC}/bin/gm" version | head -1 | awk '{print $1, $2}')"
done

# ---------------------------------------------------------------------------
echo "==> Linking and running a program that uses every library"
cat > "${RELOC}/smoke.cpp" <<'CPP'
#include <json/json.h>
#include <zstd.h>
#include <mosquitto.h>
#include <libusb-1.0/libusb.h>
#include <zip.h>
#include <ares.h>
#include <brotli/encode.h>
#include <drogon/drogon.h>
#include <Magick++.h>
#include <gst/gst.h>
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
    mosquitto_lib_cleanup();
    libusb_context* usb = nullptr;
    if (libusb_init(&usb) != 0) { printf("libusb\n"); return 1; }
    libusb_exit(usb);
    int err = 0;
    if (zip_open("/nonexistent/x.zip", 0, &err) != nullptr || err == 0) { printf("libzip\n"); return 1; }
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
    for (const char* e : {"playbin", "osxaudiosink", "avdec_aac", "glimagesink", "rtspsrc"}) {
        GstElementFactory* f = gst_element_factory_find(e);
        if (!f) { printf("GStreamer: no %s\n", e); return 1; }
        gst_object_unref(f);
    }
    printf("all libraries OK\n");
    return 0;
}
CPP
INC=(-I"${RELOC}/include" -I"${RELOC}/include/GraphicsMagick" -I"${GST}/include/gstreamer-1.0"
     -I"${GST}/include/glib-2.0" -I"${GST}/lib/glib-2.0/include" -I"${GST}/include")
LIBS=(-L"${RELOC}/lib" -L"${GST}/lib" -ljsoncpp -lzstd -lmosquitto -lusb-1.0 -lzip -lcares
      -lbrotlienc -ldrogon -ltrantor -lGraphicsMagick++ -lGraphicsMagick -lgstreamer-1.0 -lgobject-2.0 -lglib-2.0
      -Wl,-rpath,"${RELOC}/lib" -Wl,-rpath,"${GST}/lib")
if ! clang++ -std=c++20 ${FPP_ARCH_FLAGS} -mmacosx-version-min="${MACOSX_DEPLOYMENT_TARGET}" \
        "${INC[@]}" "${RELOC}/smoke.cpp" "${LIBS[@]}" -o "${RELOC}/smoke" 2>&1 | tail -20; then
    FAILURES+=("smoke test does not link")
fi
if [ -x "${RELOC}/smoke" ]; then
    for a in ${FPP_ARCHS}; do
        # No DYLD_ variables (arch drops them anyway): the rpaths alone must find everything.
        if out=$(cd "${RELOC}" && env GST_PLUGIN_SYSTEM_PATH_1_0="${GST}/lib/gstreamer-1.0" \
                 GST_PLUGIN_SCANNER_1_0="${GST}/libexec/gstreamer-1.0/gst-plugin-scanner" \
                 GST_REGISTRY_1_0="${RELOC}/registry-${a}.bin" arch -"${a}" ./smoke 2>&1) &&
           printf '%s\n' "${out}" | grep -qx "all libraries OK"; then
            echo "    ${a}: all libraries OK"
        else
            echo "    ${a}: FAILED:"
            printf '%s\n' "${out}" | sed 's/^/        /'

            FAILURES+=("smoke test ${a}")
        fi
    done
else
    FAILURES+=("smoke test not built")
fi

if [ ${#FAILURES[@]} -gt 0 ]; then
    echo "verify_bundle: FAILED: ${FAILURES[*]}"
    exit 1
fi
echo "verify_bundle: the bundle works from ${RELOC}"
