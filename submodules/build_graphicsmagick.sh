#!/bin/bash

set -e

. ../env.sh

# GraphicsMagick's release tarball (pinned in GRAPHICSMAGICK_VERSION, shared
# with the Windows leg, which downloads its Windows build). Its coders are
# built into the library (no modules folder to ship and point at), with
# PNG, JPEG, TIFF, FreeType, libxml2 and zlib from GStreamer.
VERSION=$(pin GRAPHICSMAGICK_VERSION version)
SHA=$(pin GRAPHICSMAGICK_VERSION source_sha256)
DL="${FPP_DEPS_DIR}/submodules/.downloads"
mkdir -p "${DL}"
fetch "https://downloads.sourceforge.net/project/graphicsmagick/graphicsmagick/${VERSION}/GraphicsMagick-${VERSION}.tar.xz" \
    "${DL}/GraphicsMagick-${VERSION}.tar.xz" "${SHA}"

WORK=$(mktemp -d)
trap 'rm -rf "${WORK}"' EXIT
tar -xJf "${DL}/GraphicsMagick-${VERSION}.tar.xz" -C "${WORK}"
cd "${WORK}/GraphicsMagick-${VERSION}"
PKG_CONFIG_LIBDIR="${FPP_GST}/lib/pkgconfig" ./configure --prefix="${FPP_DEPS_DIR}" \
    --enable-shared --disable-static --without-modules --with-quantum-depth=16 \
    --disable-openmp --disable-dependency-tracking --without-perl --without-x \
    --without-lcms2 --without-webp --without-jxl --without-zstd --without-lzma --without-bzlib \
    --without-jbig --without-wmf --without-trio --without-dps --without-fpx --without-gslib \
    --with-png --with-jpeg --with-tiff --with-ttf --with-xml --with-zlib \
    CPPFLAGS="-I${FPP_GST}/include" \
    CFLAGS="-O2 ${FPP_ARCH_FLAGS} -mmacosx-version-min=${MACOSX_DEPLOYMENT_TARGET}" \
    CXXFLAGS="-O2 ${FPP_ARCH_FLAGS} -mmacosx-version-min=${MACOSX_DEPLOYMENT_TARGET}" \
    LDFLAGS="-L${FPP_GST}/lib ${FPP_LDPAD} ${FPP_ARCH_FLAGS} -mmacosx-version-min=${MACOSX_DEPLOYMENT_TARGET}"
make -j "${NUMCPUS}"
make install
# Documentation and the man pages are not needed.
rm -rf "${FPP_DEPS_DIR}/share/doc/GraphicsMagick" "${FPP_DEPS_DIR}/share/man"
