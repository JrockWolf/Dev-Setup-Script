#!/usr/bin/env bash
# ================================================================
#  dwm build helper
#  Downloads the dwm release config.h is written for, compiles it with
#  that config.h and installs it to /usr/local/bin. Run as root (or with
#  sudo); needs a C compiler, make and the X11, Xft and Xinerama headers.
#
#    build.sh [path/to/config.h]
# ================================================================

set -euo pipefail

VERSION=6.8
SHA256=bcf540589ad174d4073f4efa658828411e2f5ba63196cfaf6b71363700f590b7
CONFIG="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/config.h}"

# The same file from several places; the checksum decides what gets built
SOURCES=(
    "https://dl.suckless.org/dwm/dwm-$VERSION.tar.gz"
    "https://deb.debian.org/debian/pool/main/d/dwm/dwm_$VERSION.orig.tar.gz"
    "http://archive.ubuntu.com/ubuntu/pool/universe/d/dwm/dwm_$VERSION.orig.tar.gz"
)

build_dir="$(mktemp -d)"
trap 'rm -rf "$build_dir"' EXIT

fetch() {
    if command -v curl >/dev/null; then curl -fsSL --connect-timeout 15 --retry 2 -o "$2" "$1"
    else wget -qT 15 -O "$2" "$1"
    fi
}

for url in "${SOURCES[@]}"; do
    echo "[INFO] Downloading $url"
    if fetch "$url" "$build_dir/dwm.tar.gz" \
        && echo "$SHA256  $build_dir/dwm.tar.gz" | sha256sum -c - >/dev/null 2>&1; then
        found=1
        break
    fi
done
if [[ -z "${found:-}" ]]; then
    echo "[ERROR] Could not download dwm $VERSION with the expected checksum." >&2
    exit 1
fi

tar -xzf "$build_dir/dwm.tar.gz" -C "$build_dir"
src="$build_dir/dwm-$VERSION"
cp "$CONFIG" "$src/config.h"

echo "[INFO] Compiling dwm $VERSION..."
make -C "$src" --no-print-directory install
echo "[OK] dwm $VERSION installed to /usr/local/bin/dwm"
