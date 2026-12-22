#!/bin/bash

set -e

. ../env.sh

# For PHP's zip extension. zlib is the system's; encryption is CommonCrypto's.
cmake_install libzip libzip/build-mac \
    -DENABLE_BZIP2=OFF -DENABLE_LZMA=OFF -DENABLE_ZSTD=OFF \
    -DENABLE_GNUTLS=OFF -DENABLE_MBEDTLS=OFF -DENABLE_OPENSSL=OFF -DENABLE_COMMONCRYPTO=ON \
    -DBUILD_TOOLS=OFF -DBUILD_REGRESS=OFF -DBUILD_OSSFUZZ=OFF -DBUILD_EXAMPLES=OFF -DBUILD_DOC=OFF \
    -DZLIB_ROOT="$(xcrun --show-sdk-path)/usr"
