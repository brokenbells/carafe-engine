#!/bin/bash
# Lays out out/Libraries the way Carafe expects (the same layout as the engine it ran before),
# makes it relocatable and packs Libraries.tar.gz.
set -euo pipefail
cd "$(dirname "$0")/.."
source versions.env
ROOT=$PWD
OUT=$ROOT/out
LIB=$OUT/Libraries
rm -rf "$OUT" && mkdir -p "$LIB/Wine"

# Wine itself.
cp -R stage/bin stage/lib "$LIB/Wine/"
mkdir -p "$LIB/Wine/share" && cp -R stage/share/wine "$LIB/Wine/share/"
rm -rf "$LIB/Wine/lib/pkgconfig"

# Mono and Gecko, where Wine looks for them before downloading. Wine only accepts the exact
# versions it was built for; any other makes every new prefix stop at a download dialog.
addons=work/sources/wine/dlls/appwiz.cpl/addons.c
for pair in "MONO_VERSION:$MONO_VERSION" "GECKO_VERSION:$GECKO_VERSION"; do
    wanted=$(grep -E "#define ${pair%%:*} " "$addons" | grep -oE '"[^"]+"' | tr -d '"')
    if [[ $wanted != "${pair#*:}" ]]; then
        echo "error: Wine expects ${pair%%:*} $wanted, versions.env has ${pair#*:}" >&2
        exit 1
    fi
done
mkdir -p "$LIB/Wine/share/wine/mono" "$LIB/Wine/share/wine/gecko"
tar xJf "inputs/${MONO_URL##*/}" -C "$LIB/Wine/share/wine/mono"
tar xJf "inputs/${GECKO_X86_URL##*/}" -C "$LIB/Wine/share/wine/gecko"
tar xJf "inputs/${GECKO_X86_64_URL##*/}" -C "$LIB/Wine/share/wine/gecko"

# MoltenVK, which Wine's Vulkan driver loads.
tar xf "inputs/${MOLTENVK_URL##*/}" -C work MoltenVK/MoltenVK/dynamic/dylib/macOS/libMoltenVK.dylib
# The release is universal; the engine's Mac side is x86_64 only.
lipo -thin x86_64 work/MoltenVK/MoltenVK/dynamic/dylib/macOS/libMoltenVK.dylib -output "$LIB/Wine/lib/libMoltenVK.dylib"

# DXMT: its Direct3D DLLs are Wine builtins, so Wine loads them only from a folder it searches for
# builtins. They stay out of Wine's own folder (that would replace Wine's Direct3D for every
# bottle); Carafe puts Libraries/DXMT first on WINEDLLPATH_FIRST (patch 0002) for DXMT bottles.
# The Metal bridge they call (winemetal) lives in Wine itself.
tar xzf "inputs/${DXMT_URL##*/}" -C work
DXMT=work/v$DXMT_VERSION
mkdir -p "$LIB/DXMT/x86_64-windows" "$LIB/DXMT/i386-windows"
for dll in d3d10core d3d11 dxgi nvapi64 nvngx; do
    [[ -f $DXMT/x86_64-windows/$dll.dll ]] && cp "$DXMT/x86_64-windows/$dll.dll" "$LIB/DXMT/x86_64-windows/"
done
for dll in d3d10core d3d11 dxgi; do cp "$DXMT/i386-windows/$dll.dll" "$LIB/DXMT/i386-windows/"; done
cp "$DXMT/x86_64-unix/winemetal.so" "$LIB/Wine/lib/wine/x86_64-unix/"
cp "$DXMT/x86_64-windows/winemetal.dll" "$LIB/Wine/lib/wine/x86_64-windows/"
cp "$DXMT/i386-windows/winemetal.dll" "$LIB/Wine/lib/wine/i386-windows/"

# DXVK (macOS build): d3d11 and d3d10core only. Carafe pairs them with Wine's own dxgi (see Carafe's
# WineRunner), which the release doesn't include anyway.
tar xzf "inputs/${DXVK_URL##*/}" -C work
DXVK=work/dxvk-macOS-async-v$DXVK_VERSION-repack
mkdir -p "$LIB/DXVK/x64" "$LIB/DXVK/x32"
cp "$DXVK"/x64/{d3d11,d3d10core}.dll "$LIB/DXVK/x64/"
cp "$DXVK"/x32/{d3d11,d3d10core}.dll "$LIB/DXVK/x32/"

# Libraries Wine opens by name at run time (dlopen) rather than linking, so the scan below can't
# see them: FreeType (text), GnuTLS and its dependencies (HTTPS), SDL2 (controllers). Each is
# copied under the exact name Wine asks for; Wine's loader looks for them in Wine/lib.
for name in $(strings "$LIB"/Wine/lib/wine/x86_64-unix/*.so | grep -oE '^lib[A-Za-z0-9_.+-]+\.dylib$' | sort -u); do
    if [[ -f deps/lib/$name ]]; then
        cp -L "deps/lib/$name" "$LIB/Wine/lib/$name" && chmod u+w "$LIB/Wine/lib/$name"
    fi
done

# GStreamer's plugins (the media stack; see build-media.sh), which Carafe points GStreamer at
# through GST_PLUGIN_SYSTEM_PATH_1_0. The scan below brings in what they link.
mkdir -p "$LIB/Wine/lib/gstreamer-1.0"
cp deps/lib/gstreamer-1.0/*.dylib "$LIB/Wine/lib/gstreamer-1.0/"

# Copy the libraries Wine's unix side links (from deps/), then point every reference at @rpath.
is_macho() { file -b "$1" | grep -q "Mach-O"; }
# A library's first entry is its own install name, not a dependency; it's left out.
foreign_deps() {
    otool -L "$1" | grep $'^\t' | awk '{print $1}' | grep -vxF "$(otool -D "$1" | tail -n +2)" \
        | grep -E "^(/usr/local|/opt|$ROOT)/" || true
}
queue=()
while IFS= read -r -d '' file; do is_macho "$file" && queue+=("$file"); done < <(find "$LIB/Wine" -type f -print0)
# Dependencies of the copied libraries come from deps/ under their own version names
# (libnettle.8.dylib → libnettle.8.11.dylib); copy them by the name they're referenced as.
i=0
while (( i < ${#queue[@]} )); do
    file=${queue[$i]}; i=$((i + 1))
    for dep in $(foreign_deps "$file"); do
        name=${dep##*/}
        if [[ ! -f $LIB/Wine/lib/$name ]]; then
            cp -L "$dep" "$LIB/Wine/lib/$name" && chmod u+w "$LIB/Wine/lib/$name"
            queue+=("$LIB/Wine/lib/$name")
        fi
        install_name_tool -change "$dep" "@rpath/$name" "$file" 2>/dev/null
    done
done
for file in "${queue[@]}"; do
    # Meson and FFmpeg record the build's own deps/lib as an rpath; it means nothing elsewhere.
    for path in $(otool -l "$file" | grep -A2 LC_RPATH | awk '$1 == "path" {print $2}' | grep "^$ROOT/" || true); do
        install_name_tool -delete_rpath "$path" "$file"
    done
    case $file in
        "$LIB/Wine/lib/gstreamer-1.0/"*) install_name_tool -id "@rpath/gstreamer-1.0/${file##*/}" "$file" 2>/dev/null
            rpath=@loader_path/.. ;;
        "$LIB/Wine/lib/"*.dylib) install_name_tool -id "@rpath/${file##*/}" "$file" 2>/dev/null
            rpath=@loader_path ;;
        "$LIB/Wine/bin/"*) rpath=@loader_path/../lib ;;
        "$LIB/Wine/lib/wine/"*-unix/*) rpath=@loader_path/../.. ;;
        *) rpath= ;;
    esac
    if [[ -n $rpath ]] && ! otool -l "$file" | grep -A2 LC_RPATH | grep -q "path $rpath "; then
        install_name_tool -add_rpath "$rpath" "$file" 2>/dev/null || true
    fi
done

# Mac tools winetricks runs (build-tools.sh): separate programs, not linked into Wine.
mkdir -p "$LIB/Tools/bin"
cp deps/tools/bin/cabextract "$LIB/Tools/bin/"
codesign -f -s - "$LIB/Tools/bin/cabextract"

# Debug sections out of the Windows-side files; ad-hoc signatures back on the Mac side.
find "$LIB/Wine/lib/wine/x86_64-windows" -type f \( -name "*.dll" -o -name "*.exe" -o -name "*.sys" \) \
    -exec "$(brew --prefix)/bin/x86_64-w64-mingw32-strip" --strip-debug {} +
find "$LIB/Wine/lib/wine/i386-windows" -type f \( -name "*.dll" -o -name "*.exe" -o -name "*.sys" \) \
    -exec "$(brew --prefix)/bin/i686-w64-mingw32-strip" --strip-debug {} +
for file in "${queue[@]}"; do codesign -f -s - "$file" 2>/dev/null; done

cat > "$LIB/CarafeEngine.txt" <<INFO
carafe-engine $ENGINE_VERSION
CrossOver sources $CROSSOVER_VERSION, MoltenVK $MOLTENVK_VERSION, DXMT $DXMT_VERSION, DXVK $DXVK_VERSION,
wine-mono $MONO_VERSION, wine-gecko $GECKO_VERSION
Media (LGPL, decoders only): $(for u in "$GSTREAMER_URL" "$FFMPEG_URL" "$GLIB_URL"; do n=${u##*/}; printf "%s " "${n%.tar.*}"; done)
Tools: cabextract ${CABEXTRACT_URL##*/} (GPL-3.0-or-later, a separate program)
Patches: $(cd patches && ls *.patch 2>/dev/null | tr '\n' ' ')
INFO
cp NOTICE "$LIB/NOTICE"

# Every component's license text, from its pinned source or (for binary releases) licenses/.
L=$LIB/LICENSES
mkdir -p "$L"
license() { # archive, member inside it, name to save as
    tar -xOf "inputs/${1##*/}" "$2" > "$L/$3" || { echo "error: no $2 in ${1##*/}" >&2; exit 1; }
}
cp work/sources/wine/COPYING.LIB "$L/Wine-COPYING.LIB.txt"
cp work/sources/wine/LICENSE "$L/Wine-LICENSE.txt"
license "$GMP_URL" gmp-6.3.0/COPYING.LESSERv3 GMP-COPYING.LESSERv3.txt
license "$NETTLE_URL" nettle-3.10.2/COPYING.LESSERv3 Nettle-COPYING.LESSERv3.txt
license "$LIBTASN1_URL" libtasn1-4.21.0/COPYING.LESSERv2 libtasn1-COPYING.LESSERv2.txt
license "$GNUTLS_URL" gnutls-3.8.14/COPYING.LESSERv2 GnuTLS-COPYING.LESSERv2.txt
license "$FREETYPE_URL" freetype-2.15.0/docs/FTL.TXT FreeType-FTL.txt
license "$SDL2_URL" SDL2-2.32.10/LICENSE.txt SDL2-LICENSE.txt
license "$MOLTENVK_URL" MoltenVK/LICENSE MoltenVK-LICENSE.txt
license "$PCRE2_URL" pcre2-10.49/LICENCE.md PCRE2-LICENCE.md
license "$LIBFFI_URL" libffi-3.8.2/LICENSE libffi-LICENSE.txt
license "$PROXY_LIBINTL_URL" proxy-libintl-0.5/COPYING proxy-libintl-COPYING.txt
license "$GLIB_URL" glib-2.88.4/COPYING GLib-COPYING.txt
license "$FFMPEG_URL" ffmpeg-8.0.4/COPYING.LGPLv2.1 FFmpeg-COPYING.LGPLv2.1.txt
license "$FFMPEG_URL" ffmpeg-8.0.4/LICENSE.md FFmpeg-LICENSE.md
license "$GSTREAMER_URL" gstreamer-1.28.9/COPYING GStreamer-COPYING.txt
license "$GST_BASE_URL" gst-plugins-base-1.28.9/COPYING gst-plugins-base-COPYING.txt
license "$GST_GOOD_URL" gst-plugins-good-1.28.9/COPYING gst-plugins-good-COPYING.txt
license "$GST_BAD_URL" gst-plugins-bad-1.28.9/COPYING gst-plugins-bad-COPYING.txt
license "$GST_LIBAV_URL" gst-libav-1.28.9/COPYING gst-libav-COPYING.txt
license "$CABEXTRACT_URL" cabextract-1.12/COPYING cabextract-COPYING.txt
cp licenses/*.txt "$L/"
tar czf "$OUT/Libraries.tar.gz" -C "$OUT" Libraries
shasum -a 256 "$OUT/Libraries.tar.gz" | tee "$OUT/Libraries.tar.gz.sha256"
du -sh "$LIB"
