#!/bin/sh
# make-bundle-manifest.sh — rewrites targets/<target>/bundle.manifest (packages of the downloaded fallback
# runtime) for the architecture of that target, starting from the manifest of another target.
# Same packages as the current manifest; file names and sha256 from the OpenWrt 21.02.0 Packages
# indexes (feeds base, packages, telephony) of that architecture, each index checked with usign against
# the "21.02 release builds" key found in /etc/opkg/keys of the extracted RutOS rootfs.
# Needs: the SDK Docker volume (usign of the SDK host tools: run the driver stage first) and an
# extracted rootfs of the target (build/extract-rutos-rootfs.sh).
# Usage: sh build/make-bundle-manifest.sh <target> [source target, default rut360]
set -eu
REPO=$(cd "$(dirname "$0")/.." && pwd)
T=${1:?usage: make-bundle-manifest.sh <target> [source target]}; SRC=${2:-rut360}
for t in "$T" "$SRC"; do case "$t" in *[!a-z0-9]*) echo "invalid target: $t" >&2; exit 2 ;; esac
	[ -f "$REPO/targets/$t/target.conf" ] || { echo "unknown target: $t" >&2; exit 2; }; done
# shellcheck source=/dev/null
. "$REPO/targets/$T/target.conf"
IMG=${IMG:-gsmgw-ci}
DREPO=$( (cd "$REPO" && pwd -W) 2>/dev/null || echo "$REPO")
# rootfs of the first firmware of the target (its opkg keys check the indexes)
FW=$(grep -v "^#" "$REPO/targets/$T/FIRMWARES" | awk 'NF{print $1; exit}')
FS=$REPO/dl/firmware/rootfs-$FW
[ -d "$FS" ] || { echo "rootfs-$FW not extracted (sh build/extract-rutos-rootfs.sh $T)" >&2; exit 1; }
# the script rewrites the manifest in place: start from the source target's one
[ "$SRC" = "$T" ] || cp "$REPO/targets/$SRC/bundle.manifest" "$REPO/targets/$T/bundle.manifest"
MSYS_NO_PATHCONV=1 docker run --rm -e ARCH="$ARCH" -v "$VOL_SDK":/sdk:ro -v "$DREPO":/repo \
	-v "$DREPO/dl/firmware/${FS##*/}/etc/opkg/keys":/keys:ro "$IMG" sh -c '
	set -e
	U=/sdk/staging_dir/host/bin/usign
	[ -x "$U" ] || { echo "usign missing from the SDK volume (run the driver stage first)"; exit 1; }
	W=$(mktemp -d)
	for f in base packages telephony; do
		B=https://downloads.openwrt.org/releases/21.02.0/packages/$ARCH/$f
		curl -fsS -o "$W/Packages.$f" "$B/Packages" && curl -fsS -o "$W/Packages.$f.sig" "$B/Packages.sig"
		"$U" -V -q -m "$W/Packages.$f" -x "$W/Packages.$f.sig" -P /keys || { echo "usign: index $f REJECTED"; exit 1; }
		echo "index $f: signature OK"
	done
	python3 -I /repo/build/bundle-manifest.py --arch "$ARCH" --indexes "$W" \
		--manifest /repo/targets/'"$T"'/bundle.manifest'
