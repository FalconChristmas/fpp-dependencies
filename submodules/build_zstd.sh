#!/bin/bash

set -e

. ../env.sh

# zstd's CMake project (build/cmake): the shared library and its headers.
cmake_install zstd/build/cmake zstd/build-mac \
    -DZSTD_BUILD_SHARED=ON -DZSTD_BUILD_STATIC=OFF -DZSTD_BUILD_PROGRAMS=OFF \
    -DZSTD_BUILD_TESTS=OFF -DZSTD_MULTITHREAD_SUPPORT=ON -DZSTD_LEGACY_SUPPORT=OFF
