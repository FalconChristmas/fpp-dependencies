#!/bin/bash

set -e

. ../env.sh

# ffmpeg and ffprobe from submodules/ffmpeg (FFMPEG_VERSION), for FPP's web
# UI. Static FFmpeg libraries, so the two programs carry their own copy and
# nothing here links them (GStreamer has its own FFmpeg). LGPL: no
# --enable-gpl. Only Apple system libraries (zlib, bzip2, iconv,
# AudioToolbox, VideoToolbox) are used: --disable-autodetect keeps anything
# installed on the build Mac out.
#
# Built per architecture and joined with lipo; the x86 assembly needs nasm.
# -liconv by hand: configure enables iconv without adding macOS's libiconv.
SRC="${FPP_DEPS_DIR}/submodules/ffmpeg"
VERSION=$(pin FFMPEG_VERSION version)
want=${VERSION##*-g}
got=$(git -C "${SRC}" rev-parse HEAD)
case "${got}" in
    "${want}"*) ;;
    *) echo "build_ffmpeg: submodules/ffmpeg is at ${got:0:10}, FFMPEG_VERSION says ${VERSION}" >&2; exit 1 ;;
esac

BUILD_ARCH=$(uname -m)
WORK=$(mktemp -d)
trap 'rm -rf "${WORK}"' EXIT

for a in ${FPP_ARCHS}; do
    echo "==> ffmpeg ${VERSION} (${a})"
    mkdir -p "${WORK}/${a}"
    cd "${WORK}/${a}"
    CROSS=()
    if [ "${a}" != "${BUILD_ARCH}" ]; then
        CROSS=(--enable-cross-compile --target-os=darwin)
    fi
    "${SRC}/configure" --prefix="${WORK}/stage-${a}" --arch="${a}" --cc="clang -arch ${a}" "${CROSS[@]}" \
        --extra-cflags="-mmacosx-version-min=${MACOSX_DEPLOYMENT_TARGET}" \
        --extra-ldflags="-mmacosx-version-min=${MACOSX_DEPLOYMENT_TARGET} ${FPP_LDPAD}" \
        --extra-libs=-liconv \
        --disable-shared --enable-static --disable-doc --disable-debug \
        --disable-ffplay --enable-ffmpeg --enable-ffprobe \
        --disable-autodetect --enable-zlib --enable-bzlib --enable-iconv \
        --enable-audiotoolbox --enable-videotoolbox --enable-pthreads
    make -j"${NUMCPUS}"
    make install
done

cd "${FPP_DEPS_DIR}"
mkdir -p bin
for p in ffmpeg ffprobe; do
    lipo -create $(for a in ${FPP_ARCHS}; do echo "${WORK}/stage-${a}/bin/${p}"; done) -output "bin/${p}"
done

# LGPL: FFmpeg's license and the source of this exact commit.
LIC="${FPP_DEPS_DIR}/licenses/ffmpeg"
rm -rf "${LIC}"
mkdir -p "${LIC}"
cp "${SRC}/LICENSE.md" "${SRC}/COPYING.LGPLv2.1" "${LIC}/"
git -C "${SRC}" archive --format=tar.gz --prefix="ffmpeg-${VERSION}/" -o "${LIC}/ffmpeg-${VERSION}.tar.gz" HEAD
cat > "${LIC}/SOURCE.txt" <<TXT
bin/ffmpeg and bin/ffprobe are FFmpeg ${VERSION}, built from
https://github.com/FFmpeg/FFmpeg/commit/${got}
under the GNU Lesser General Public License version 2.1 or later
(COPYING.LGPLv2.1, LICENSE.md), configured without --enable-gpl or
--enable-nonfree. Its complete source is ffmpeg-${VERSION}.tar.gz in this folder.
TXT
echo "==> ffmpeg ${VERSION} done"
