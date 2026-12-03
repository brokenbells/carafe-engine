#!/bin/bash
# Configures and builds CrossOver's Wine: the unix half x86_64 under Rosetta, the PE half (i386
# and x86_64 Windows DLLs) with mingw-w64. Installs into stage/.
set -euo pipefail
cd "$(dirname "$0")/.."
source versions.env
ROOT=$PWD

if [[ ! -d work/sources/wine ]]; then
    mkdir -p work
    tar xzf "inputs/${CROSSOVER_URL##*/}" -C work sources/wine
    # Carafe's own changes (patches/, in order); see the README.
    for patch in patches/*.patch; do
        [[ -e $patch ]] || continue
        echo "Applying $patch"
        patch -p1 -d work/sources/wine --forward --batch < "$patch"
    done
fi

# Everything below runs as x86_64: the compiler, configure's checks and the tools it builds.
DEPS=$ROOT/deps
BREW=$(brew --prefix)
export PATH="$BREW/opt/bison/bin:$BREW/opt/flex/bin:$BREW/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export MACOSX_DEPLOYMENT_TARGET=$MACOS_DEPLOYMENT_TARGET
export CC="ccache clang -arch x86_64"
export CXX="ccache clang++ -arch x86_64"
export x86_64_CC="ccache x86_64-w64-mingw32-gcc"
export i386_CC="ccache i686-w64-mingw32-gcc"
# MoltenVK (universal library plus the Vulkan headers) from its pinned release, for configure to
# find and winevulkan to build against; the bundle step ships the same library.
MVK=$ROOT/work/moltenvk
if [[ ! -f $MVK/lib/libMoltenVK.dylib ]]; then
    mkdir -p "$MVK/lib" work/mvk-unpack
    tar xf "inputs/${MOLTENVK_URL##*/}" -C work/mvk-unpack MoltenVK/MoltenVK/include MoltenVK/MoltenVK/dynamic/dylib/macOS
    cp -R work/mvk-unpack/MoltenVK/MoltenVK/include "$MVK/"
    cp work/mvk-unpack/MoltenVK/MoltenVK/dynamic/dylib/macOS/libMoltenVK.dylib "$MVK/lib/"
fi

# Everything Wine links comes from deps/ and MoltenVK.
export CPPFLAGS="-I$DEPS/include -I$MVK/include"
export LDFLAGS="-L$DEPS/lib -L$MVK/lib -Wl,-headerpad_max_install_names"
export PKG_CONFIG_PATH="$DEPS/lib/pkgconfig" PKG_CONFIG_LIBDIR="$DEPS/lib/pkgconfig"
export CCACHE_DIR="$ROOT/.ccache"

mkdir -p work/build
cd work/build
if [[ ! -f Makefile ]]; then
    arch -x86_64 ../sources/wine/configure \
        --prefix="$ROOT/stage" \
        --enable-archs=i386,x86_64 \
        --disable-tests \
        --without-x \
        --without-wayland \
        --without-alsa --without-oss --without-pulse --without-udev --without-v4l2 \
        --without-dbus --without-capi --without-sane --without-gphoto --without-pcap \
        --without-gstreamer --without-ffmpeg \
        --with-coreaudio --with-freetype --with-gnutls --with-sdl --with-vulkan \
        --with-mingw
fi
# configure's summary of what it left out, for the log.
grep -E "^configure: (WARNING|libs)" config.log | tail -40 || true

arch -x86_64 make -j"$(sysctl -n hw.ncpu)"
arch -x86_64 make install-lib
