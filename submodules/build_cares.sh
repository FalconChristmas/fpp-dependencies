#!/bin/bash

set -e

. ../env.sh

# For trantor's (drogon's) asynchronous DNS, as in FPP's own drogon packages.
# pipe2() is in the newer macOS SDKs but only newer macOS has it: CMake's
# link check finds it, so it is ruled out (c-ares then uses pipe()).
cmake_install c-ares c-ares/build-mac \
    -DCARES_SHARED=ON -DCARES_STATIC=OFF -DCARES_BUILD_TOOLS=OFF -DCARES_BUILD_TESTS=OFF \
    -DHAVE_PIPE2=OFF
