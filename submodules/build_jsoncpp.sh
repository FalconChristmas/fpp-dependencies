#!/bin/bash

set -e

. ../env.sh

# Shared, as on FPPOS (Debian's libjsoncpp): libfpp and the output plugins
# pass Json::Value between them, so they must share one copy.
cmake_install jsoncpp jsoncpp/build-mac \
    -DJSONCPP_WITH_TESTS=OFF -DJSONCPP_WITH_POST_BUILD_UNITTEST=OFF \
    -DJSONCPP_WITH_PKGCONFIG_SUPPORT=ON -DJSONCPP_WITH_CMAKE_PACKAGE=ON \
    -DBUILD_STATIC_LIBS=OFF -DBUILD_OBJECT_LIBS=OFF
