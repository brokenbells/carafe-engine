#!/bin/bash
# Mac tools winetricks runs for Carafe's Components, built universal (they run natively, not
# under Wine) into deps/tools: cabextract, which most Microsoft redistributables need.
set -euo pipefail
cd "$(dirname "$0")/.."
source versions.env
ROOT=$PWD
TOOLS=$ROOT/deps/tools
marker=$TOOLS/.cabextract-$CABEXTRACT_SHA256
if [[ -f $marker ]]; then echo "cabextract already built"; exit 0; fi

rm -rf work/tools && mkdir -p work/tools "$TOOLS"
tar xzf "inputs/${CABEXTRACT_URL##*/}" -C work/tools
dir=work/tools/$(basename "${CABEXTRACT_URL##*/}" .tar.gz)
export MACOSX_DEPLOYMENT_TARGET=$MACOS_DEPLOYMENT_TARGET
(cd "$dir" && ./configure --prefix="$TOOLS" --disable-dependency-tracking \
    CC="clang -arch arm64 -arch x86_64" CFLAGS="-O2" && make -j"$(sysctl -n hw.ncpu)" && make install)
lipo -info "$TOOLS/bin/cabextract"
"$TOOLS/bin/cabextract" --version
touch "$marker"
