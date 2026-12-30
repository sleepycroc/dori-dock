#!/bin/sh
# Builds the Mac programs into OUTDIR (default: build/ in the repository root).
set -eu

if [ "$#" -gt 1 ]; then
	echo "usage: phone/build.sh [outdir]" >&2
	exit 64
fi
root=$(cd "$(dirname "$0")/.." && pwd)
out=${1:-"$root/build"}
mkdir -p "$out"
out=$(cd "$out" && pwd)

cd "$root/phone/daemon"
go build -trimpath -o "$out/" ./cmd/dori-dock-phone ./cmd/dori-dock-phone-devclient ./cmd/dori-dock-phone-fakepush
