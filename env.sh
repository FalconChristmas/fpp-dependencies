# env.sh - sourced by build.sh and every submodules/build_*.sh, so every
# library is built for the same macOS, architectures and output layout.

# --- macOS targets ---
# FPP.app runs on macOS 12 and later, on Apple silicon and Intel, like xLights.
export MACOSX_DEPLOYMENT_TARGET=12.0
export FPP_ARCHS="arm64 x86_64"
export FPP_ARCH_FLAGS="-arch arm64 -arch x86_64"

# --- output layout ---
# lib/ include/ bin/ share/ hold what this repo builds (shared libraries with
# @rpath install names); GStreamer.framework/ is GStreamer's own package.
# Everything here links GStreamer's OpenSSL, curl, libxml2 and image
# libraries, so there is one copy of each in FPP.app.
FPP_DEPS_DIR=$( cd -- "$( dirname -- "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )
export FPP_DEPS_DIR
export FPP_GST="${FPP_DEPS_DIR}/GStreamer.framework/Versions/1.0"
export NUMCPUS=$(sysctl -n hw.ncpu)

# Room in every Mach-O file for make_relocatable.py to rewrite its install
# names and rpaths.
export FPP_LDPAD="-Wl,-headerpad_max_install_names"

# One place for the CMake settings every CMake library shares.  Install names
# are @rpath/<name>; make_relocatable.sh gives every file the rpaths to find
# lib/ and GStreamer's lib/ wherever the bundle is unpacked.
FPP_CMAKE_ARGS=(
    -G Ninja
    -DCMAKE_BUILD_TYPE=Release
    -DBUILD_SHARED_LIBS=ON
    -DBUILD_TESTING=OFF
    "-DCMAKE_OSX_ARCHITECTURES=arm64;x86_64"
    "-DCMAKE_OSX_DEPLOYMENT_TARGET=${MACOSX_DEPLOYMENT_TARGET}"
    "-DCMAKE_INSTALL_PREFIX=${FPP_DEPS_DIR}"
    -DCMAKE_INSTALL_LIBDIR=lib
    -DCMAKE_INSTALL_NAME_DIR=@rpath
    "-DCMAKE_PREFIX_PATH=${FPP_DEPS_DIR};${FPP_GST}"
    -DCMAKE_FIND_FRAMEWORK=LAST
    # Nothing from Homebrew or MacPorts, which a developer's Mac may have.
    "-DCMAKE_IGNORE_PREFIX_PATH=/opt/homebrew;/usr/local;/opt/local"
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5
    "-DCMAKE_SHARED_LINKER_FLAGS=${FPP_LDPAD}"
    "-DCMAKE_MODULE_LINKER_FLAGS=${FPP_LDPAD}"
    "-DCMAKE_EXE_LINKER_FLAGS=${FPP_LDPAD}"
)

# Read KEY from a pin file (key=value lines, '#' comments).
pin() {
    local v
    v=$(sed -n "s/^$2=//p" "${FPP_DEPS_DIR}/$1")
    if [ -z "${v}" ]; then
        echo "$1: '$2' is missing" >&2
        return 1
    fi
    echo "${v}"
}

# Download URL to FILE and check it against SHA256.
fetch() {
    local url="$1" file="$2" sha="$3" got
    if [ ! -f "${file}" ] || [ "$(shasum -a 256 "${file}" | awk '{print $1}')" != "${sha}" ]; then
        curl -L --fail --retry 3 --retry-delay 5 -o "${file}" "${url}"
    fi
    got=$(shasum -a 256 "${file}" | awk '{print $1}')
    if [ "${got}" != "${sha}" ]; then
        echo "fetch: ${file} has sha256 ${got}, expected ${sha}" >&2
        return 1
    fi
}

# Build a CMake project into the bundle: cmake_install SOURCE BUILD [options]
cmake_install() {
    local src="$1" build="$2"
    shift 2
    rm -rf "${build}"
    cmake -S "${src}" -B "${build}" "${FPP_CMAKE_ARGS[@]}" "$@"
    cmake --build "${build}" --parallel "${NUMCPUS}"
    cmake --install "${build}"
    rm -rf "${build}"
}
