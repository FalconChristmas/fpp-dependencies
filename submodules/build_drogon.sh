#!/bin/bash

set -e

. ../env.sh

# drogon as FPP 11 uses it on the appliance: FalconChristmas/drogon's fpp
# branch (upstream 1.9.14), built with the same options as its .debs. trantor
# (its submodule) first, then drogon against it.
git -C drogon submodule update --init

# trantor builds with -Werror, and macOS's libc++ marks std::future::get()
# [[nodiscard]] (Debian's libstdc++ doesn't).
cmake_install drogon/trantor drogon/trantor/build-mac \
    -DBUILD_C-ARES=ON -DTRANTOR_USE_TLS=openssl "-DOPENSSL_ROOT_DIR=${FPP_GST}" \
    -DCMAKE_CXX_FLAGS=-Wno-error=unused-result
cmake_install drogon drogon/build-mac \
    -DUSE_SUBMODULE=OFF -DBUILD_CTL=OFF -DBUILD_EXAMPLES=OFF -DBUILD_ORM=ON -DBUILD_REDIS=OFF \
    -DBUILD_POSTGRESQL=OFF -DBUILD_MYSQL=OFF -DBUILD_SQLITE=OFF -DBUILD_YAML_CONFIG=OFF -DBUILD_BROTLI=ON \
    "-DOPENSSL_ROOT_DIR=${FPP_GST}" -DCMAKE_CXX_FLAGS=-Wno-error=unused-result
