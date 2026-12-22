#!/bin/bash

set -e

. ../env.sh

# Both architectures in one configure: libusb is plain C with nothing
# architecture-specific in its configure checks. pipe2() is in the newer
# macOS SDKs but only newer macOS has it, so it is ruled out (libusb then
# uses pipe()).
cd libusb
git clean -fdxq
git checkout -q .
autoreconf -fi
./configure --prefix="${FPP_DEPS_DIR}" --enable-shared --disable-static \
    --disable-dependency-tracking --disable-examples-build --disable-tests-build \
    ac_cv_func_pipe2=no \
    CFLAGS="-O2 ${FPP_ARCH_FLAGS} -mmacosx-version-min=${MACOSX_DEPLOYMENT_TARGET}" \
    LDFLAGS="${FPP_LDPAD} ${FPP_ARCH_FLAGS} -mmacosx-version-min=${MACOSX_DEPLOYMENT_TARGET}"
make -j "${NUMCPUS}"
make install
# Leave the submodule as it was checked out.
git clean -fdxq
git checkout -q .
