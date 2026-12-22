#!/bin/bash

set -e

. ../env.sh

# PHP's release tarball (pinned in PHP_VERSION with the Windows leg's
# download): php-fpm, which FPP's front door runs, and the php command line
# its scripts use. The extensions FPP's pages use are compiled in, with
# OpenSSL, curl, libxml2 and zlib from GStreamer; opcache is PHP's one
# loadable extension (lib/php/extensions/opcache.so).
#
# configure tests and picks per architecture, so each is built on its own and
# the two joined with lipo.
VERSION=$(pin PHP_VERSION version)
SHA=$(pin PHP_VERSION source_sha256)
DL="${FPP_DEPS_DIR}/submodules/.downloads"
mkdir -p "${DL}"
fetch "https://www.php.net/distributions/php-${VERSION}.tar.xz" "${DL}/php-${VERSION}.tar.xz" "${SHA}"

SDK=$(xcrun --show-sdk-path)
BUILD_ARCH=$(uname -m)
WORK=$(mktemp -d)
trap 'rm -rf "${WORK}"' EXIT

for a in ${FPP_ARCHS}; do
    echo "==> php ${VERSION} (${a})"
    mkdir -p "${WORK}/${a}"
    tar -xJf "${DL}/php-${VERSION}.tar.xz" -C "${WORK}/${a}"
    cd "${WORK}/${a}/php-${VERSION}"
    CROSS=()
    if [ "${a}" != "${BUILD_ARCH}" ]; then
        # Name both, so configure doesn't take this Mac's architecture for
        # the target's (opcache's JIT backend is picked from it).
        h=${a/arm64/aarch64}
        b=${BUILD_ARCH/arm64/aarch64}
        CROSS=(--host="${h}-apple-darwin" --build="${b}-apple-darwin"
               # Checks configure can only answer by running a test program,
               # as it does for the native half (macOS has all of these).
               php_cv_shm_ipc=yes php_cv_shm_mmap_anon=yes php_cv_shm_mmap_posix=yes)
    fi
    PKG_CONFIG_LIBDIR="${FPP_GST}/lib/pkgconfig:${FPP_DEPS_DIR}/lib/pkgconfig" ./configure "${CROSS[@]}" \
        --prefix=/usr/local/fpp-php --disable-all --disable-cgi --disable-phpdbg --enable-fpm \
        --enable-cli --without-pear --disable-opcache-jit \
        --enable-ctype --enable-dom --enable-fileinfo --enable-filter --enable-session \
        --enable-simplexml --enable-tokenizer --enable-bcmath --enable-xml --enable-xmlreader \
        --enable-xmlwriter --with-libxml --enable-mbstring --disable-mbregex --enable-sockets \
        --enable-posix --enable-pcntl --enable-phar --enable-opcache \
        --with-curl --with-openssl --with-zlib --with-zip --with-iconv="${SDK}/usr" \
        CC="clang -arch ${a}" CXX="clang++ -arch ${a}" \
        CFLAGS="-O2 -mmacosx-version-min=${MACOSX_DEPLOYMENT_TARGET}" \
        CXXFLAGS="-O2 -mmacosx-version-min=${MACOSX_DEPLOYMENT_TARGET}" \
        LDFLAGS="${FPP_LDPAD} -mmacosx-version-min=${MACOSX_DEPLOYMENT_TARGET}"
    make -j "${NUMCPUS}"
    make install INSTALL_ROOT="${WORK}/stage-${a}"
    cd "${FPP_DEPS_DIR}/submodules"
done

# Join the two architectures' programs and opcache.
first=${FPP_ARCHS%% *}
S="${WORK}/stage-${first}/usr/local/fpp-php"
mkdir -p "${FPP_DEPS_DIR}/bin" "${FPP_DEPS_DIR}/lib/php/extensions"
join() {
    local rel="$1" out="$2" parts=()
    for a in ${FPP_ARCHS}; do
        parts+=("${WORK}/stage-${a}/usr/local/fpp-php/${rel}")
    done
    lipo -create "${parts[@]}" -output "${out}"
}
join bin/php "${FPP_DEPS_DIR}/bin/php"
join sbin/php-fpm "${FPP_DEPS_DIR}/bin/php-fpm"
OPC=$(cd "${S}" && ls lib/php/extensions/*/opcache.so)
join "${OPC}" "${FPP_DEPS_DIR}/lib/php/extensions/opcache.so"
cp "${WORK}/${first}/php-${VERSION}/php.ini-production" "${FPP_DEPS_DIR}/lib/php/php.ini-production"
