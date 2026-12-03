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
fi

# Everything below runs as x86_64: the compiler, configure's checks and the tools it builds.
export PATH="/usr/local/opt/bison/bin:/usr/local/opt/flex/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export MACOSX_DEPLOYMENT_TARGET
export CC="ccache clang -arch x86_64"
export CXX="ccache clang++ -arch x86_64"
export x86_64_CC="ccache x86_64-w64-mingw32-gcc"
export i386_CC="ccache i686-w64-mingw32-gcc"
export CPPFLAGS="-I/usr/local/include"
export LDFLAGS="-L/usr/local/lib -Wl,-headerpad_max_install_names"
export PKG_CONFIG_PATH="/usr/local/lib/pkgconfig:/usr/local/share/pkgconfig"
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
        --with-coreaudio --with-freetype --with-gnutls --with-sdl --with-vulkan --with-opengl \
        --with-mingw
fi
# configure's summary of what it left out, for the log.
grep -E "^configure: (WARNING|libs)" config.log | tail -40 || true

arch -x86_64 make -j"$(sysctl -n hw.ncpu)"
arch -x86_64 make install-lib
