#!/bin/bash
# Installs an x86_64 Homebrew in /usr/local (under Rosetta) and the formulas the build needs.
set -euo pipefail
cd "$(dirname "$0")/.."
source versions.env

if [[ ! -x /usr/local/bin/brew ]]; then
    NONINTERACTIVE=1 arch -x86_64 /bin/bash -c \
        "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
fi
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 HOMEBREW_NO_ANALYTICS=1
# shellcheck disable=SC2086
arch -x86_64 /usr/local/bin/brew install $BREW_BUILD_FORMULAS $BREW_LIBRARY_FORMULAS
mkdir -p work
arch -x86_64 /usr/local/bin/brew list --versions > work/brew-versions.txt
cat work/brew-versions.txt
