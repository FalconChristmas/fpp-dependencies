#!/bin/bash

set -e

. ../env.sh

# git's release tarball (pinned in GIT_VERSION): the git program and its https
# helper, which is all that cloning and updating a plugin takes. They find
# each other from bin/git's own location (RUNTIME_PREFIX):
#
#   bin/git  libexec/git-core/git-remote-http(s)  share/git-core/templates
#
# Built with nothing but what macOS has. Its curl (unlike GStreamer's) trusts
# the certificates in the Mac's keychain.
VERSION=$(pin GIT_VERSION version)
TARBALL="git-${VERSION}.tar.xz"
DL="${FPP_DEPS_DIR}/submodules/.downloads"
mkdir -p "${DL}"
fetch "https://mirrors.edge.kernel.org/pub/software/scm/git/${TARBALL}" "${DL}/${TARBALL}" "$(pin GIT_VERSION source_sha256)"

WORK=$(mktemp -d)
trap 'rm -rf "${WORK}"' EXIT
tar -xJf "${DL}/${TARBALL}" -C "${WORK}"
cd "${WORK}/git-${VERSION}"

FLAGS="${FPP_ARCH_FLAGS} -mmacosx-version-min=${MACOSX_DEPLOYMENT_TARGET}"
OPTIONS=(prefix=/fpp-git CC=clang "CFLAGS=-O2 ${FLAGS}" "LDFLAGS=${FLAGS} ${FPP_LDPAD}"
    RUNTIME_PREFIX=1 SKIP_DASHED_BUILT_INS=1 APPLE_COMMON_CRYPTO=1 NO_OPENSSL=1
    NO_GETTEXT=1 NO_PERL=1 NO_PYTHON=1 NO_TCLTK=1 NO_RUST=1 NO_EXPAT=1
    NO_FINK=1 NO_DARWIN_PORTS=1 NO_HOMEBREW=1)
# The system's PATH: git's Makefile looks for tools and libraries on it.
PATH=/usr/bin:/bin:/usr/sbin:/sbin make -j "${NUMCPUS}" "${OPTIONS[@]}" git git-remote-http
PATH=/usr/bin:/bin:/usr/sbin:/sbin make -C templates "${OPTIONS[@]}"

cd "${FPP_DEPS_DIR}"
SRC="${WORK}/git-${VERSION}"
rm -rf libexec/git-core share/git-core licenses/git
mkdir -p bin libexec/git-core share/git-core licenses/git
strip -S -x -o bin/git "${SRC}/git"
strip -S -x -o libexec/git-core/git-remote-http "${SRC}/git-remote-http"
chmod 755 bin/git libexec/git-core/git-remote-http
# strip leaves the linker's signature broken, and arm64 runs nothing unsigned.
codesign --force --sign - bin/git libexec/git-core/git-remote-http
ln -s git-remote-http libexec/git-core/git-remote-https
# An empty set: the samples are of no use here, but git warns with no folder.
mkdir -p share/git-core/templates/info
cp "${SRC}/templates/blt/info/exclude" share/git-core/templates/info/

cp "${SRC}/COPYING" licenses/git/
cp "${DL}/${TARBALL}" licenses/git/
cat > licenses/git/SOURCE.txt <<TXT
bin/git and libexec/git-core/git-remote-http are git ${VERSION}, built
unmodified from https://www.kernel.org/pub/software/scm/git/${TARBALL}
under the GNU General Public License version 2 (COPYING). Its complete source
is ${TARBALL} in this folder; the script that built it is
submodules/build_git.sh of https://github.com/FalconChristmas/fpp-dependencies
TXT
echo "==> git ${VERSION} done"
