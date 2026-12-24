#!/bin/bash
#
# build.sh - build the macOS dependency bundle, output/fpp-macOS-dependencies.tar.zst:
# FPP's dependencies for macOS 12 and later, universal (Apple silicon and
# Intel). See README.deps.
#
#   ./build.sh                   everything, then verify and package
#   ./build.sh zstd jsoncpp      just those steps (iterating on a library)

# Fail loudly. Every step is piped through tee, so without pipefail a step
# that dies would leave this script exiting 0. run_step checks each step's
# own status and collects failures, so one broken library does not hide the
# rest.
set -o pipefail

FAILED=()

run_step() {            # run_step <label> <command...>
    local label="$1"; shift
    if [ ${#ONLY[@]} -gt 0 ] && [[ " ${ONLY[*]} " != *" ${label} "* ]]; then
        return
    fi
    echo "==> ${label}"
    "$@" 2>&1 | tee "./build_${label}.log"
    local rc=${PIPESTATUS[0]}
    if [ "${rc}" -ne 0 ]; then
        echo "!!! ${label} FAILED (rc=${rc})"
        FAILED+=("${label}")
    fi
}

ONLY=("$@")

. ./env.sh

# The tools the steps need beyond Xcode's (CI: brew install autoconf automake
# libtool cmake ninja pkgconf zstd nasm).
missing=()
for t in cmake ninja autoreconf automake pkg-config zstd nasm; do
    command -v "${t}" >/dev/null || missing+=("${t}")
done
command -v glibtoolize >/dev/null || command -v libtoolize >/dev/null || missing+=("libtool")
if [ ${#missing[@]} -gt 0 ]; then
    echo "build.sh: missing build tools: ${missing[*]}" >&2
    exit 1
fi

echo "Base Dir:  ${FPP_DEPS_DIR}"

# Prune the output tree on a full build: it is otherwise never cleaned, so
# files that move or are renamed between versions linger and can shadow the
# current ones.
if [ ${#ONLY[@]} -eq 0 ]; then
    rm -rf "${FPP_DEPS_DIR}/lib" "${FPP_DEPS_DIR}/include" "${FPP_DEPS_DIR}/bin" \
           "${FPP_DEPS_DIR}/share" "${FPP_DEPS_DIR}/libexec" "${FPP_DEPS_DIR}/GStreamer.framework" "${FPP_DEPS_DIR}/licenses"
fi
mkdir -p "${FPP_DEPS_DIR}/lib" "${FPP_DEPS_DIR}/include" "${FPP_DEPS_DIR}/bin" "${FPP_DEPS_DIR}/share"

git submodule update --init --force

cd submodules

# GStreamer first: most of what follows links its OpenSSL, curl, libxml2,
# zlib and image libraries.
run_step gstreamer ./install_gstreamer.sh
run_step zstd ./build_zstd.sh
run_step jsoncpp ./build_jsoncpp.sh
run_step brotli ./build_brotli.sh
run_step cares ./build_cares.sh
run_step mosquitto ./build_mosquitto.sh
run_step libusb ./build_libusb.sh
run_step libzip ./build_libzip.sh
run_step drogon ./build_drogon.sh
run_step graphicsmagick ./build_graphicsmagick.sh
run_step jq ./build_jq.sh
# After libzip, which its zip extension uses.
run_step php ./build_php.sh
run_step ffmpeg ./build_ffmpeg.sh
run_step git ./build_git.sh

cd ..

# --- newer-macOS APIs -------------------------------------------------------------
# A library that calls a function newer than MACOSX_DEPLOYMENT_TARGET links
# (weakly) and then crashes on an older Mac. clang warns; make that fatal.
NEWER=$(grep -l "is only available on macOS" submodules/build_*.log 2> /dev/null)
if [ -n "${NEWER}" ]; then
    echo "build.sh: these use functions newer than macOS ${MACOSX_DEPLOYMENT_TARGET}:"
    # BSD sed has no \x1b escape, so strip the colour codes with a real ESC.
    grep -h "is only available on macOS" ${NEWER} | sed "s/$(printf '\033')\[[0-9;]*m//g" | sort -u | head -20
    FAILED+=("newer-macos-api")
fi

# --- make relocatable ---------------------------------------------------------
run_step relocatable python3 -I "${FPP_DEPS_DIR}/make_relocatable.py" "${FPP_DEPS_DIR}"

if [ ${#ONLY[@]} -gt 0 ]; then
    if [ ${#FAILED[@]} -gt 0 ]; then
        echo "build.sh: FAILED steps: ${FAILED[*]}"
        exit 1
    fi
    echo "build.sh: ${ONLY[*]} built (a partial build is not verified or packaged)"
    exit 0
fi

# --- verify -------------------------------------------------------------------
# A build script can return 0 having produced nothing: check what FPP links,
# then that the bundle works from somewhere else (verify_bundle.sh).
EXPECTED="lib/libzstd.dylib lib/libjsoncpp.dylib lib/libbrotlienc.dylib lib/libcares.dylib \
lib/libmosquitto.dylib lib/libusb-1.0.dylib lib/libzip.dylib lib/libtrantor.dylib lib/libdrogon.dylib \
lib/libGraphicsMagick.dylib lib/libGraphicsMagick++.dylib lib/libGraphicsMagickWand.dylib \
lib/php/extensions/opcache.so bin/php bin/php-fpm bin/jq bin/gm bin/ffmpeg bin/ffprobe \
licenses/ffmpeg/SOURCE.txt bin/git libexec/git-core/git-remote-https licenses/git/SOURCE.txt \
GStreamer.framework/Versions/1.0/lib/libgstreamer-1.0.0.dylib"
MISSING=()
for f in ${EXPECTED}; do
    [ -e "${FPP_DEPS_DIR}/${f}" ] || MISSING+=("${f}")
done
if [ ${#MISSING[@]} -gt 0 ]; then
    echo "build.sh: bundle is missing: ${MISSING[*]}"
    FAILED+=("verify")
fi

run_step usable "${FPP_DEPS_DIR}/verify_bundle.sh" "${FPP_DEPS_DIR}"

if [ ${#FAILED[@]} -gt 0 ]; then
    echo ""
    echo "build.sh: FAILED steps: ${FAILED[*]}"
    exit 1
fi
echo "build.sh: all steps succeeded, everything expected is present, and the bundle is relocatable."

# --- stamp and package ----------------------------------------------------------
# What produced this bundle, so a report can be matched to it.
{
    echo "built_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "macos_target=${MACOSX_DEPLOYMENT_TARGET}"
    echo "archs=${FPP_ARCHS}"
    echo "xcode=$(xcodebuild -version 2> /dev/null | tr '\n' ' ')"
    echo "gstreamer=$(pin GSTREAMER_VERSION version)"
    echo "php=$(pin PHP_VERSION version)"
    echo "graphicsmagick=$(pin GRAPHICSMAGICK_VERSION version)"
    echo "ffmpeg=$(pin FFMPEG_VERSION version)"
    echo "git=$(pin GIT_VERSION version)"
    git submodule status | awk '{ sub("submodules/", "", $2); print $2 "=" $3 " " $1 }'
} > "${FPP_DEPS_DIR}/BUILD_INFO.txt"

# The archive's top-level folder and file names are what consumers (FPP's
# build) download and unpack: keep them fixed.
ARCHIVE_NAME="fpp-macOS-dependencies"
rm -rf output
mkdir -p output
tar -c -s "|^\./|${ARCHIVE_NAME}/|" ./lib ./include ./bin ./libexec ./share ./GStreamer.framework ./licenses ./BUILD_INFO.txt \
  | zstd -19 -T0 -f -o "output/${ARCHIVE_NAME}.tar.zst"
ls -la output
