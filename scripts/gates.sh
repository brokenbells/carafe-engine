#!/bin/bash
# Release gates: each catches a known way to ship a broken engine. Exits non-zero on the first
# group that fails, after printing every problem in it.
set -uo pipefail
cd "$(dirname "$0")/.."
source versions.env
ROOT=$PWD
LIB=$ROOT/out/Libraries
WINE=$LIB/Wine
failures=0
fail() { echo "GATE FAILED: $*" >&2; failures=$((failures + 1)); }
pass() { echo "gate ok: $*"; }
# macOS has no timeout(1).
timeout() { perl -e 'alarm shift; exec @ARGV or die "exec: $!"' "$@"; }

machos=()
while IFS= read -r -d '' file; do file -b "$file" | grep -q Mach-O && machos+=("$file"); done < <(find "$WINE" "$LIB/Tools" -type f -print0)
echo "${#machos[@]} Mach-O files"

# 1. Relocatable: nothing points outside the bundle except the system.
bad=0
for file in "${machos[@]}"; do
    # Dependency lines are indented; the rest are headers naming the file (one per architecture).
    if otool -L "$file" | grep $'^\t' | awk '{print $1}' | grep -E "^(/usr/local|/opt|$ROOT)" >/dev/null; then
        fail "absolute dependency in ${file#"$LIB"/}: $(otool -L "$file" | grep $'^\t' | grep -E "/usr/local|/opt|$ROOT" | head -2 | tr -s ' ')"
        bad=1
    fi
    if otool -l "$file" | grep -A2 LC_RPATH | grep -E "path (/usr/local|/opt|$ROOT)" >/dev/null; then
        fail "absolute rpath in ${file#"$LIB"/}"; bad=1
    fi
done
(( bad == 0 )) && pass "relocatable"

# 2. Every bundled library and unix module loads.
clang -arch x86_64 -o "$ROOT/work/dlopen-check" tools/dlopen-check.c
loadable=()
for file in "${machos[@]}"; do [[ $file == *.dylib || $file == *.so ]] && loadable+=("$file"); done
if arch -x86_64 "$ROOT/work/dlopen-check" "${loadable[@]}"; then pass "${#loadable[@]} libraries load"; else fail "libraries don't load"; fi

# 3. Every library Wine's modules open by name is in the bundle or the system. System libraries
# live only in the shared cache on current macOS, so they're checked by loading them. A few are
# optional: Wine runs without them and only that feature is missing.
optional="libodbc.dylib" # ODBC database drivers (odbc32); the previous engine had none either
bad=0
for name in $(strings "$WINE"/lib/wine/x86_64-unix/*.so | grep -oE '^lib[A-Za-z0-9_.+-]+\.dylib$' | sort -u); do
    if [[ -f $WINE/lib/$name ]]; then continue; fi
    if arch -x86_64 "$ROOT/work/dlopen-check" "/usr/lib/$name" 2>/dev/null; then echo "system: $name"; continue; fi
    if [[ " $optional " == *" $name "* ]]; then echo "optional, not bundled: $name"; continue; fi
    fail "Wine opens $name, which isn't bundled or in the system"; bad=1
done
(( bad == 0 )) && pass "libraries Wine opens by name are bundled"

# 3b. The 32-bit Windows half is there.
for dll in kernel32.dll ntdll.dll user32.dll d3d11.dll; do
    [[ -f $WINE/lib/wine/i386-windows/$dll ]] || fail "missing i386-windows/$dll"
done
pass "i386 half present"

# 4. Windows-side files carry no debug sections.
debug=$(find "$WINE/lib/wine" -name "*.dll" -path "*-windows/*" -exec "$(brew --prefix)/bin/x86_64-w64-mingw32-objdump" -h {} + 2>/dev/null \
    | grep -c "\.debug_" || true)
if (( debug == 0 )); then pass "PE files stripped"; else fail "$debug debug sections left in PE files"; fi

# 5. Nothing needs a newer macOS than Carafe's floor.
bad=0
for file in "${machos[@]}"; do
    minos=$(vtool -show-build "$file" 2>/dev/null | awk '/minos/ {print $2; exit}')
    [[ -z $minos ]] && minos=$(otool -l "$file" | awk '/LC_VERSION_MIN_MACOSX/ {getline; getline; print $2; exit}')
    if [[ -n $minos ]] && [[ $(printf '%s\n%s\n' "$minos" "$MACOS_DEPLOYMENT_TARGET" | sort -V | tail -1) != "$MACOS_DEPLOYMENT_TARGET" ]]; then
        fail "${file#"$LIB"/} needs macOS $minos"; bad=1
    fi
done
(( bad == 0 )) && pass "minos <= $MACOS_DEPLOYMENT_TARGET"

# 6. Licenses: every bundled library is on the allow-list (see NOTICE).
bad=0
for dylib in "$WINE"/lib/*.dylib; do
    name=${dylib##*/}
    if ! grep -E "^${name%%.*}[ .]" tools/allowed-libraries.txt >/dev/null; then
        fail "$name isn't on tools/allowed-libraries.txt"; bad=1
    fi
done
for plugin in "$WINE"/lib/gstreamer-1.0/*.dylib; do
    [[ -e $plugin ]] || continue
    [[ ${plugin##*/} == libgst*.dylib ]] || { fail "${plugin##*/} in gstreamer-1.0 isn't a GStreamer plugin"; bad=1; }
done
# FFmpeg says itself how it was configured: anything but LGPL means GPL or non-free code got in.
clang -arch x86_64 -o "$ROOT/work/media-license" tools/media-license.c
ffmpeg_libs=()
for stem in avcodec avformat avutil avfilter swresample swscale; do
    for dylib in "$WINE"/lib/lib$stem.*.dylib; do [[ -e $dylib ]] && ffmpeg_libs+=("$dylib" "${stem}_license"); done
done
if (( ${#ffmpeg_libs[@]} > 0 )) && ! arch -x86_64 "$ROOT/work/media-license" "${ffmpeg_libs[@]}"; then
    fail "FFmpeg isn't LGPL-only"; bad=1
fi
for tool in "$LIB"/Tools/bin/*; do
    grep -E "^${tool##*/} " tools/allowed-tools.txt >/dev/null || { fail "${tool##*/} isn't on tools/allowed-tools.txt"; bad=1; }
done
(( bad == 0 )) && pass "licenses"

# 6b. GStreamer finds the elements Wine's winegstreamer builds its pipelines from, in the bundled
# plugins alone. gst-inspect comes from deps/ and is pointed at the bundle's libraries.
GST_ELEMENTS="decodebin appsrc appsink videoconvert audioconvert audioresample videoflip deinterlace
    capsfilter qtdemux matroskademux avidemux wavparse h264parse avdec_h264 avdec_aac"
export GST_PLUGIN_SYSTEM_PATH_1_0=$WINE/lib/gstreamer-1.0 GST_REGISTRY_FORK=no
export GST_REGISTRY_1_0=$ROOT/work/gst-registry.bin GST_PLUGIN_PATH_1_0=
rm -f "$GST_REGISTRY_1_0"
inspect=$ROOT/work/gst-inspect-1.0
cp deps/bin/gst-inspect-1.0 "$inspect" && chmod u+w "$inspect"
for dep in $(otool -L "$inspect" | grep $'^\t' | awk '{print $1}' | grep "^$ROOT/"); do
    install_name_tool -change "$dep" "@rpath/${dep##*/}" "$inspect"
done
for path in $(otool -l "$inspect" | grep -A2 LC_RPATH | awk '$1 == "path" {print $2}'); do
    install_name_tool -delete_rpath "$path" "$inspect"
done
install_name_tool -add_rpath "$WINE/lib" "$inspect" && codesign -f -s - "$inspect" 2>/dev/null
bad=0
for element in $GST_ELEMENTS; do
    arch -x86_64 "$inspect" --exists "$element" || { fail "GStreamer element $element missing"; bad=1; }
done
(( bad == 0 )) && pass "GStreamer elements present"

if (( failures > 0 )); then echo "$failures gate(s) failed before running Wine" >&2; exit 1; fi

# 7. It runs: version, a fresh prefix, a window, and downloads over HTTP and HTTPS.
export WINEPREFIX=$ROOT/work/gate-prefix WINEDEBUG=-all
rm -rf "$WINEPREFIX"
"$WINE/bin/wine" --version || fail "wine --version"
timeout 600 "$WINE/bin/wine" wineboot -u && "$WINE/bin/wineserver" -w || fail "wineboot"
[[ -f $WINEPREFIX/system.reg ]] && pass "prefix created" || fail "no prefix"

"$WINE/bin/wine" notepad &
found=0
for _ in $(seq 1 30); do
    sleep 2
    count=$(swift tools/wine-windows.swift 2>/dev/null || echo 0)
    if (( count > 0 )); then found=1; break; fi
done
(( found == 1 )) && pass "notepad opened a window" || fail "no window from notepad within 60 s"
"$WINE/bin/wineserver" -k; sleep 2

# Carafe's extra-arguments patch: a cmd.exe started by another process gets the arguments the
# registry names for it.
printf 'REGEDIT4\r\n\r\n[HKEY_CURRENT_USER\\Software\\Wine\\AppDefaults\\cmd.exe]\r\n"ExtraArguments"="/c echo carafe-extra-args"\r\n' \
    > "$WINEPREFIX/drive_c/extra.reg"
timeout 120 "$WINE/bin/wine" regedit /S 'C:\extra.reg'
if timeout 120 "$WINE/bin/wine" cmd /c cmd 2>/dev/null | tr -d '\r' | grep -q "carafe-extra-args"; then
    pass "extra arguments for named executables"
else
    fail "extra arguments weren't added"
fi
printf 'REGEDIT4\r\n\r\n[-HKEY_CURRENT_USER\\Software\\Wine\\AppDefaults\\cmd.exe]\r\n' > "$WINEPREFIX/drive_c/extra.reg"
timeout 120 "$WINE/bin/wine" regedit /S 'C:\extra.reg'
"$WINE/bin/wineserver" -w

# Media Foundation decodes an H.264 video (made here with AVFoundation; nothing third-party).
"$(brew --prefix)/bin/x86_64-w64-mingw32-gcc" -municode -O2 -o "$WINEPREFIX/drive_c/mf-decode.exe" tools/mf-decode.c \
    -lmfplat -lmfreadwrite -lmfuuid -lole32
swift tools/make-test-video.swift "$WINEPREFIX/drive_c/test.mp4" 2>/dev/null
if timeout 300 "$WINE/bin/wine" 'C:\mf-decode.exe' 'C:\test.mp4'; then
    pass "Media Foundation decodes H.264"
else
    fail "Media Foundation didn't decode the test video"
fi
"$WINE/bin/wineserver" -k; sleep 2

# DXMT loads in place of Wine's own Direct3D 11 when its folder is searched first, and reaches
# feature level 11_0, in 64- and 32-bit programs. Wine's own level is logged for comparison.
for arch in x86_64 i686; do
    "$(brew --prefix)/bin/$arch-w64-mingw32-gcc" -O2 -o "$WINEPREFIX/drive_c/d3d11-probe-$arch.exe" \
        tools/d3d11-probe.c -ld3d11
    echo "Wine's own Direct3D 11 ($arch): $(timeout 120 "$WINE/bin/wine" "C:\\d3d11-probe-$arch.exe" | tr -d '\r')"
    "$WINE/bin/wineserver" -k; sleep 2
    result=$(WINEDLLPATH_FIRST="$LIB/DXMT" WINEDLLOVERRIDES="d3d10core,d3d11,dxgi=b" \
        timeout 120 "$WINE/bin/wine" "C:\\d3d11-probe-$arch.exe" | tr -d '\r')
    echo "DXMT ($arch): $result"
    if [[ $result =~ ^level\ 0xb[01]00\ wined3d\ no ]]; then
        pass "DXMT loads and reaches Direct3D 11 ($arch)"
    else
        fail "DXMT didn't load or didn't reach feature level 11_0 ($arch)"
    fi
    "$WINE/bin/wineserver" -k; sleep 2
done

# Wine's own Direct3D 9 creates a hardware device (DirectX 9 games run on it), 64- and 32-bit. Its
# default renderer is OpenGL, which hosted runners' virtual GPU doesn't offer; there it's checked
# through Wine's Vulkan renderer instead, and the log says so.
for arch in x86_64 i686; do
    "$(brew --prefix)/bin/$arch-w64-mingw32-gcc" -O2 -o "$WINEPREFIX/drive_c/d3d9-probe-$arch.exe" \
        tools/d3d9-probe.c -ld3d9 -lgdi32 -luser32
    result=$(timeout 120 "$WINE/bin/wine" "C:\\d3d9-probe-$arch.exe" | tr -d '\r')
    echo "Direct3D 9 ($arch, default renderer): $result"
    "$WINE/bin/wineserver" -k; sleep 2
    if [[ $result != "d3d9 hal "* ]]; then
        result=$(WINE_D3D_CONFIG=renderer=vulkan timeout 120 "$WINE/bin/wine" "C:\\d3d9-probe-$arch.exe" | tr -d '\r')
        echo "Direct3D 9 ($arch, Vulkan renderer): $result"
        "$WINE/bin/wineserver" -k; sleep 2
    fi
    [[ $result == "d3d9 hal "* ]] && pass "Direct3D 9 device ($arch)" || fail "no Direct3D 9 device ($arch)"
done

# DXVK, in a prefix the way Carafe sets it up (its d3d11 and d3d10core native, Wine's own dxgi),
# creates a Direct3D 11 device at feature level 11_0 in 64- and 32-bit programs.
for arch in x86_64 i686; do
    if [[ $arch == x86_64 ]]; then dxvk=$LIB/DXVK/x64 system=system32 pe=x86_64-windows
    else dxvk=$LIB/DXVK/x32 system=syswow64 pe=i386-windows; fi
    for dll in d3d11 d3d10core; do cp "$dxvk/$dll.dll" "$WINEPREFIX/drive_c/windows/$system/$dll.dll"; done
    output=$(DXVK_STATE_CACHE=0 WINEDLLOVERRIDES="d3d10core,d3d11=n,b" timeout 120 "$WINE/bin/wine" "C:\\d3d11-probe-$arch.exe" 2>&1 | tr -d '\r')
    result=$(grep -E '^level ' <<< "$output")
    echo "DXVK ($arch): $result"
    if [[ $result =~ ^level\ 0xb[01]00 ]] && grep -q 'DXVK: v.*(macOS)' <<< "$output"; then
        pass "DXVK reaches Direct3D 11 ($arch)"
    else
        grep -E 'DXVK|err' <<< "$output" | head -20; fail "DXVK didn't create a Direct3D 11 device ($arch)"
    fi
    "$WINE/bin/wineserver" -k; sleep 2
    # Wine's own copies back, for the gates after this one.
    for dll in d3d11 d3d10core; do cp "$WINE/lib/wine/$pe/$dll.dll" "$WINEPREFIX/drive_c/windows/$system/$dll.dll"; done
done

# Many downloads at once, as game patchers do (LOTRO's fetches dozens of files in parallel).
"$(brew --prefix)/bin/x86_64-w64-mingw32-gcc" -municode -O2 -o "$WINEPREFIX/drive_c/parallel-fetch.exe" \
    tools/parallel-fetch.c -lwininet
# A released file never changes: its body is checked too, not just the status.
release_file=https://github.com/brokenbells/carafe-engine/releases/download/v0.3.0/Libraries.tar.gz.sha256
urls=()
for _ in 1 2 3 4 5 6; do urls+=(http://example.com/ https://example.com/ https://github.com/ "$release_file"); done
if timeout 300 "$WINE/bin/wine" 'C:\parallel-fetch.exe' "${urls[@]}" | tr -d '\r' > "$ROOT/work/parallel.txt" \
    && (( $(grep -c "^200 134 bytes $release_file (a380c924c118" "$ROOT/work/parallel.txt") == 6 )); then
    pass "${#urls[@]} parallel downloads over HTTP and HTTPS"
else
    cat "$ROOT/work/parallel.txt"; fail "parallel downloads"
fi
"$WINE/bin/wineserver" -k; sleep 2

# Components (winetricks) works without Homebrew: the engine's own cabextract unpacks Microsoft's
# Visual C++ runtime, which replaces Wine's own msvcp140.dll.
if PATH="$WINE/bin:$LIB/Tools/bin:/usr/bin:/bin:/usr/sbin:/sbin" WINE="$WINE/bin/wine" \
    WINESERVER="$WINE/bin/wineserver" WINETRICKS_LATEST_VERSION_CHECK=disabled W_CACHE="$ROOT/work/winetricks-cache" \
    timeout 900 sh "inputs/${WINETRICKS_URL##*/}" -q vcrun2022 > "$ROOT/work/winetricks.log" 2>&1 \
    && grep -qx vcrun2022 "$WINEPREFIX/winetricks.log" \
    && ! grep -q "Wine builtin DLL" "$WINEPREFIX/drive_c/windows/system32/msvcp140.dll"; then
    pass "winetricks vcrun2022 without Homebrew"
else
    tail -30 "$ROOT/work/winetricks.log"; fail "winetricks vcrun2022"
fi
"$WINE/bin/wineserver" -k; sleep 2

cp tools/fetch.js "$WINEPREFIX/drive_c/fetch.js"
if timeout 300 "$WINE/bin/wine" cscript //nologo 'C:\fetch.js' \
    http://example.com/ https://example.com/ https://github.com/; then
    pass "downloads over HTTP and HTTPS"
else
    fail "downloads"
fi
"$WINE/bin/wineserver" -k

if (( failures > 0 )); then echo "$failures gate(s) failed" >&2; exit 1; fi
echo "all gates passed"
