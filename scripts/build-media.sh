#!/bin/bash
# The media stack Wine plays video with, LGPL-only, built from the pinned sources as x86_64 into
# deps/ (next to the libraries build-deps.sh makes): pcre2, libffi, glib, FFmpeg (decoders only,
# no GPL or non-free parts), GStreamer and only the plugins winegstreamer uses. Each library leaves
# a marker, so a re-run continues where it stopped.
set -euo pipefail
cd "$(dirname "$0")/.."
source versions.env
ROOT=$PWD
DEPS=$ROOT/deps
mkdir -p work/media "$DEPS"

# GStreamer's parser needs a newer bison than macOS's; Homebrew's is keg-only.
BREW=$(brew --prefix)
export PATH="$BREW/opt/bison/bin:$BREW/opt/flex/bin:$PATH"
export MACOSX_DEPLOYMENT_TARGET=$MACOS_DEPLOYMENT_TARGET
export CC="clang -arch x86_64" CXX="clang++ -arch x86_64"
export CFLAGS="-O2" CPPFLAGS="-I$DEPS/include" LDFLAGS="-L$DEPS/lib -Wl,-headerpad_max_install_names"
export PKG_CONFIG_PATH="$DEPS/lib/pkgconfig" PKG_CONFIG_LIBDIR="$DEPS/lib/pkgconfig"
JOBS=$(sysctl -n hw.ncpu)

# Meson builds for x86_64 from the (arm64) host; Rosetta runs anything it needs to execute.
CROSS=$ROOT/work/media/x86_64-darwin.ini
cat > "$CROSS" <<INI
[binaries]
c = ['clang', '-arch', 'x86_64']
cpp = ['clang++', '-arch', 'x86_64']
objc = ['clang', '-arch', 'x86_64']
objcpp = ['clang++', '-arch', 'x86_64']
ar = 'ar'
strip = 'strip'
pkg-config = 'pkg-config'
exe_wrapper = ['arch', '-x86_64']

[built-in options]
c_args = ['-mmacosx-version-min=$MACOS_DEPLOYMENT_TARGET', '-I$DEPS/include']
cpp_args = ['-mmacosx-version-min=$MACOS_DEPLOYMENT_TARGET', '-I$DEPS/include']
objc_args = ['-mmacosx-version-min=$MACOS_DEPLOYMENT_TARGET', '-I$DEPS/include']
c_link_args = ['-mmacosx-version-min=$MACOS_DEPLOYMENT_TARGET', '-L$DEPS/lib', '-Wl,-headerpad_max_install_names']
cpp_link_args = ['-mmacosx-version-min=$MACOS_DEPLOYMENT_TARGET', '-L$DEPS/lib', '-Wl,-headerpad_max_install_names']
objc_link_args = ['-mmacosx-version-min=$MACOS_DEPLOYMENT_TARGET', '-L$DEPS/lib', '-Wl,-headerpad_max_install_names']

[properties]
pkg_config_libdir = '$DEPS/lib/pkgconfig'

[host_machine]
system = 'darwin'
subsystem = 'macos'
kernel = 'xnu'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
INI

unpack() { # url -> source directory
    local file="inputs/${1##*/}" dir
    dir=$(tar tf "$file" | head -1 | cut -d/ -f1)
    [[ -d work/media/$dir ]] || tar xf "$file" -C work/media
    echo "work/media/$dir"
}
done_marker() { echo "$DEPS/.media-$1"; }
step() { # name, function
    if [[ -f $(done_marker "$1") ]]; then echo "== $1: built"; return; fi
    echo "== $1"; "$2"; touch "$(done_marker "$1")"
}
meson_build() { # source dir, build name, options...
    local src=$1 name=$2; shift 2
    meson setup "work/media/build-$name" "$src" --cross-file "$CROSS" --prefix "$DEPS" --libdir lib \
        --buildtype release --default-library shared --wrap-mode nodownload "$@"
    meson compile -C "work/media/build-$name" -j "$JOBS"
    meson install -C "work/media/build-$name"
}

pcre2() {
    local src; src=$(unpack "$PCRE2_URL")
    (cd "$src" && ./configure --host=x86_64-apple-darwin --prefix="$DEPS" --enable-shared --disable-static \
        --disable-pcre2grep-libz --disable-pcre2grep-libbz2 && make -j"$JOBS" && make install)
}
libffi() {
    local src; src=$(unpack "$LIBFFI_URL")
    (cd "$src" && ./configure --host=x86_64-apple-darwin --prefix="$DEPS" --enable-shared --disable-static \
        --disable-docs && make -j"$JOBS" && make install)
}
proxy_libintl() {
    meson_build "$(unpack "$PROXY_LIBINTL_URL")" proxy-libintl
}
glib() {
    meson_build "$(unpack "$GLIB_URL")" glib -Dtests=false -Dintrospection=disabled -Ddocumentation=false \
        -Dman-pages=disabled -Dnls=disabled -Dlibmount=disabled -Dselinux=disabled -Dxattr=false \
        -Dsysprof=disabled -Dglib_debug=disabled
}
ffmpeg() {
    local src; src=$(unpack "$FFMPEG_URL")
    # LGPL only: no --enable-gpl, --enable-version3 or --enable-nonfree. Decoding: no encoders,
    # muxers or devices. VideoToolbox decodes on the Mac's media engine where it can.
    (cd "$src" && ./configure --prefix="$DEPS" --enable-cross-compile --arch=x86_64 --target-os=darwin \
        --cc="clang -arch x86_64" --extra-cflags="-mmacosx-version-min=$MACOS_DEPLOYMENT_TARGET" \
        --extra-ldflags="-mmacosx-version-min=$MACOS_DEPLOYMENT_TARGET -Wl,-headerpad_max_install_names" \
        --x86asmexe=nasm --enable-shared --disable-static --enable-pic \
        --disable-gpl --disable-nonfree --disable-programs --disable-doc --disable-encoders --disable-muxers \
        --disable-avdevice --disable-network --enable-videotoolbox \
        && make -j"$JOBS" && make install)
}
gstreamer() {
    meson_build "$(unpack "$GSTREAMER_URL")" gstreamer -Dtests=disabled -Dexamples=disabled \
        -Dbenchmarks=disabled -Ddoc=disabled -Dintrospection=disabled -Dnls=disabled -Dtools=enabled \
        -Dlibunwind=disabled -Dlibdw=disabled -Dbash-completion=disabled -Dcheck=disabled \
        -Dptp-helper=disabled
}
gst_base() { # only the plugins winegstreamer uses
    meson_build "$(unpack "$GST_BASE_URL")" gst-base -Dauto_features=disabled -Dtests=disabled \
        -Dexamples=disabled -Ddoc=disabled -Dintrospection=disabled -Dnls=disabled -Dtools=disabled \
        -Dapp=enabled -Daudioconvert=enabled -Daudioresample=enabled -Dvideoconvertscale=enabled \
        -Dtypefind=enabled -Dplayback=enabled
}
gst_good() {
    meson_build "$(unpack "$GST_GOOD_URL")" gst-good -Dauto_features=disabled -Dtests=disabled \
        -Dexamples=disabled -Ddoc=disabled -Dnls=disabled \
        -Disomp4=enabled -Dmatroska=enabled -Dwavparse=enabled -Daudioparsers=enabled -Davi=enabled \
        -Ddeinterlace=enabled -Dvideofilter=enabled
}
gst_bad() { # only h264parse and the other video parsers
    meson_build "$(unpack "$GST_BAD_URL")" gst-bad -Dauto_features=disabled -Dtests=disabled \
        -Dexamples=disabled -Ddoc=disabled -Dnls=disabled -Dintrospection=disabled -Dtools=disabled \
        -Dvideoparsers=enabled
}
gst_libav() {
    meson_build "$(unpack "$GST_LIBAV_URL")" gst-libav -Dtests=disabled -Ddoc=disabled
}

step pcre2 pcre2
step libffi libffi
step proxy-libintl proxy_libintl
step glib glib
step ffmpeg ffmpeg
step gstreamer gstreamer
step gst-base gst_base
step gst-good gst_good
step gst-bad gst_bad
step gst-libav gst_libav
ls "$DEPS/lib" | grep -E "dylib$" | head -60
ls "$DEPS/lib/gstreamer-1.0"
