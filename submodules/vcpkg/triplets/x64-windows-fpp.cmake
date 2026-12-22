# The same ABI as the rest of the Windows bundle: x64, DLLs against the
# dynamic CRT (/MD), release only.
set(VCPKG_TARGET_ARCHITECTURE x64)
set(VCPKG_CRT_LINKAGE dynamic)
set(VCPKG_LIBRARY_LINKAGE dynamic)
set(VCPKG_BUILD_TYPE release)

# GraphicsMagick with 16-bit quanta, as the macOS leg and Debian's
# libgraphicsmagick++-q16 build it: Magick++'s API (Color(Quantum, ...)) and
# so the symbols FPP links depend on it. vcpkg's port defaults to 8.
if(PORT STREQUAL "graphicsmagick")
    set(VCPKG_MAKE_CONFIGURE_OPTIONS --with-quantum-depth=16)
endif()
