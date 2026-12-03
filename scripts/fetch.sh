#!/bin/bash
# Downloads every pinned input into inputs/ and checks its SHA-256.
set -euo pipefail
cd "$(dirname "$0")/.."
source versions.env
mkdir -p inputs

fetch() { # url sha256
    local url=$1 sha=$2 file="inputs/${1##*/}"
    if [[ ! -f $file ]] || [[ $(shasum -a 256 "$file" | cut -d' ' -f1) != "$sha" ]]; then
        echo "Downloading $url"
        curl -fsSL --retry 3 -o "$file.part" "$url"
        mv "$file.part" "$file"
    fi
    local actual
    actual=$(shasum -a 256 "$file" | cut -d' ' -f1)
    if [[ $actual != "$sha" ]]; then
        echo "error: $file has SHA-256 $actual, expected $sha" >&2
        exit 1
    fi
    echo "ok $file"
}

fetch "$CROSSOVER_URL" "$CROSSOVER_SHA256"
fetch "$MOLTENVK_URL" "$MOLTENVK_SHA256"
fetch "$DXMT_URL" "$DXMT_SHA256"
fetch "$DXVK_URL" "$DXVK_SHA256"
fetch "$MONO_URL" "$MONO_SHA256"
fetch "$GECKO_X86_URL" "$GECKO_X86_SHA256"
fetch "$GECKO_X86_64_URL" "$GECKO_X86_64_SHA256"
