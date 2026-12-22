#!/bin/bash
#
# install_gstreamer.sh - put GStreamer's own macOS packages (runtime and
# devel, universal) into GStreamer.framework/ of the bundle, without
# installing anything: pkgutil unpacks the installer's payloads.
#
# Kept: everything but the static libraries (3 GB of the devel package that
# nothing here links) and Python's bindings. Its libraries load each other
# through @rpath and its .pc files through ${pcfiledir}, so it works wherever
# the bundle is unpacked. The release and its sums are pinned in
# GSTREAMER_VERSION, shared with the Windows leg.

set -e

. ../env.sh

VERSION=$(pin GSTREAMER_VERSION version)
SHA=$(pin GSTREAMER_VERSION macos_sha256)
DEVEL_SHA=$(pin GSTREAMER_VERSION macos_devel_sha256)

DL="${FPP_DEPS_DIR}/submodules/.downloads"
mkdir -p "${DL}"
BASE="https://gstreamer.freedesktop.org/data/pkg/osx/${VERSION}"
fetch "${BASE}/gstreamer-1.0-${VERSION}-universal.pkg" "${DL}/gstreamer-${VERSION}.pkg" "${SHA}"
fetch "${BASE}/gstreamer-1.0-devel-${VERSION}-universal.pkg" "${DL}/gstreamer-devel-${VERSION}.pkg" "${DEVEL_SHA}"

WORK=$(mktemp -d)
trap 'rm -rf "${WORK}"' EXIT
pkgutil --expand-full "${DL}/gstreamer-${VERSION}.pkg" "${WORK}/rt"
pkgutil --expand-full "${DL}/gstreamer-devel-${VERSION}.pkg" "${WORK}/devel"

# Each part goes where the installer would put it, relative to the framework
# (one lays out the framework's top level, the rest Versions/1.0).
FW="${FPP_DEPS_DIR}/GStreamer.framework"
rm -rf "${FW}"
mkdir -p "${FW}"
for p in "${WORK}"/rt/*.pkg "${WORK}"/devel/*.pkg; do
    [ -d "${p}/Payload" ] || continue
    loc=$(sed -n 's/.*install-location="\([^"]*\)".*/\1/p' "${p}/PackageInfo")
    case "${loc%/}" in
        /Library/Frameworks/GStreamer.framework) dest="${FW}" ;;
        /Library/Frameworks/GStreamer.framework/*) dest="${FW}/${loc#/Library/Frameworks/GStreamer.framework/}" ;;
        *) echo "install_gstreamer: $(basename "${p}") installs to ${loc}" >&2; exit 1 ;;
    esac
    mkdir -p "${dest}"
    rsync -a "${p}/Payload/" "${dest%/}/"
done
rm -f "${FW}/.gitignore"

find "${FW}" \( -name '*.a' -o -name '*.la' \) -type f -delete
# Python's bindings, and GStreamer's Python plugin with them (it can't load
# without them, and says so on every plugin scan).
rm -rf "${FW}/Versions/1.0/lib/python3."*
rm -f "${FW}/Versions/1.0/lib/gstreamer-1.0/libgstpython"*

if [ ! -f "${FW}/Versions/1.0/lib/libgstreamer-1.0.0.dylib" ] ||
   [ ! -f "${FW}/Versions/1.0/lib/pkgconfig/gstreamer-1.0.pc" ]; then
    echo "install_gstreamer: the packages hold no GStreamer ${VERSION}" >&2
    exit 1
fi
echo "GStreamer ${VERSION}: $(du -sh "${FW}" | cut -f1)"
