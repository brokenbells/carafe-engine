#!/bin/bash
# Build tools from the runner's Homebrew, then the libraries Wine's Mac side links, built from the
# pinned sources as x86_64 into deps/ (Homebrew no longer installs on Intel or under Rosetta).
set -euo pipefail
cd "$(dirname "$0")/.."
source versions.env
ROOT=$PWD
DEPS=$ROOT/deps

mkdir -p work
if [[ -z ${SKIP_BREW:-} ]]; then # SKIP_BREW=1 builds the libraries with the tools already on hand
    export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 HOMEBREW_NO_ANALYTICS=1
    # shellcheck disable=SC2086
    brew install $BREW_TOOLS
    brew list --versions $BREW_TOOLS > work/brew-versions.txt
    cat work/brew-versions.txt
fi

if [[ -f $DEPS/.done ]] && [[ $(cat "$DEPS/.done") == "$(shasum -a 256 versions.env scripts/build-deps.sh)" ]]; then
    echo "deps up to date"; exit 0
fi
rm -rf "$DEPS" work/deps && mkdir -p "$DEPS" work/deps

export MACOSX_DEPLOYMENT_TARGET=$MACOS_DEPLOYMENT_TARGET
export CC="clang -arch x86_64" CXX="clang++ -arch x86_64"
export CFLAGS="-O2" CPPFLAGS="-I$DEPS/include" LDFLAGS="-L$DEPS/lib -Wl,-headerpad_max_install_names"
export PKG_CONFIG_PATH="$DEPS/lib/pkgconfig" PKG_CONFIG_LIBDIR="$DEPS/lib/pkgconfig"
HOST=--host=x86_64-apple-darwin
JOBS=$(sysctl -n hw.ncpu)

unpack() { # url -> directory name
    local file="inputs/${1##*/}"
    tar xf "$file" -C work/deps
    tar tf "$file" | head -1 | cut -d/ -f1
}
autotools() { # url, configure flags...
    local dir; dir=$(unpack "$1"); shift
    (cd "work/deps/$dir" && arch -x86_64 ./configure "$HOST" --prefix="$DEPS" --enable-shared --disable-static "$@" \
        && arch -x86_64 make -j"$JOBS" && make install)
}

autotools "$GMP_URL"
autotools "$NETTLE_URL" --disable-documentation --disable-openssl
autotools "$LIBTASN1_URL" --disable-doc
autotools "$GNUTLS_URL" --with-included-unistring --without-p11-kit --without-idn --without-brotli \
    --without-zstd --without-tpm2 --without-tpm --disable-doc --disable-tests --disable-tools --disable-cxx \
    --disable-nls --disable-libdane --disable-full-test-suite
autotools "$FREETYPE_URL" --with-zlib=yes --with-png=no --with-harfbuzz=no --with-brotli=no --with-bzip2=no

if ! command -v cmake >/dev/null; then echo "no cmake: skipping SDL2"; ls "$DEPS/lib"; exit 0; fi
dir=$(unpack "$SDL2_URL")
cmake -S "work/deps/$dir" -B "work/deps/sdl-build" -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_ARCHITECTURES=x86_64 -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET" \
    -DCMAKE_INSTALL_PREFIX="$DEPS" -DSDL_SHARED=ON -DSDL_STATIC=OFF -DSDL_TEST=OFF
cmake --build work/deps/sdl-build -j "$JOBS" && cmake --install work/deps/sdl-build

shasum -a 256 versions.env scripts/build-deps.sh > "$DEPS/.done"
ls "$DEPS/lib"
