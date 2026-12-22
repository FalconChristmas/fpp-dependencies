#!/bin/bash

set -e

. ../env.sh

# jq's own macOS builds need macOS 14, so build it: the jq program alone,
# with libjq and oniguruma (its vendor/ submodule) linked in.
TAG=$(pin JQ_VERSION version)
cd jq
GOT=$(git describe --tags --exact-match 2> /dev/null || true)
if [ "${GOT}" != "${TAG}" ]; then
    echo "build_jq: submodules/jq is at '${GOT:-$(git rev-parse --short HEAD)}', JQ_VERSION says ${TAG}" >&2
    exit 1
fi
git submodule update --init
# A clean tree, or jq calls itself "-dirty" (its version is git describe's).
git submodule foreach --quiet 'git clean -fdxq && git checkout -q .'
git clean -fdxq
git checkout -q .
autoreconf -i
./configure --with-oniguruma=builtin --disable-shared --enable-static --disable-docs \
    --disable-maintainer-mode --disable-dependency-tracking \
    CFLAGS="-O2 ${FPP_ARCH_FLAGS} -mmacosx-version-min=${MACOSX_DEPLOYMENT_TARGET}" \
    LDFLAGS="${FPP_LDPAD} ${FPP_ARCH_FLAGS} -mmacosx-version-min=${MACOSX_DEPLOYMENT_TARGET}"
# All of it: the jq target alone does not build oniguruma first.
make -j "${NUMCPUS}"
mkdir -p "${FPP_DEPS_DIR}/bin"
cp jq "${FPP_DEPS_DIR}/bin/jq"
git submodule foreach --quiet 'git clean -fdxq && git checkout -q .'
git clean -fdxq
git checkout -q .
