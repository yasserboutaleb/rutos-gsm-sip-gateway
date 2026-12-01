#!/bin/sh
# extract-rutos-rootfs.sh — downloads the official RutOS image of a firmware listed in
# targets/<target>/FIRMWARES, checks it against the MD5 recorded there (published by Teltonika, wiki
# "<platform> Firmware checksum list") and extracts its squashfs filesystem into
# dl/firmware/rootfs-<firmware>/ (e.g. rootfs-RUT9M_R_00.07.24.8), for the runtime check and the QEMU
# bench ("runtime" and "integration-rutos" stages). Nothing from the image is executed: it is only read.
# Usage:
#   sh build/extract-rutos-rootfs.sh <target> <firmware>     e.g. rut951 RUT9M_R_00.07.24.8
#   sh build/extract-rutos-rootfs.sh <target>                every firmware of the target
set -eu
HERE=$(cd "$(dirname "$0")/.." && pwd)
T=${1:?usage: extract-rutos-rootfs.sh <target> [firmware]}
case "$T" in *[!a-z0-9]*) echo "invalid target: $T" >&2; exit 2 ;; esac
[ -f "$HERE/targets/$T/target.conf" ] || { echo "unknown target: $T" >&2; exit 2; }
# shellcheck source=/dev/null
. "$HERE/targets/$T/target.conf"
IMG=${IMG:-gsmgw-ci}
LIST=${2:-$(grep -v '^#' "$HERE/targets/$T/FIRMWARES" | awk 'NF{print $1}')}
D=$HERE/dl/firmware; mkdir -p "$D"
DREPO=$(cd "$HERE" && pwd -W 2>/dev/null || pwd)
for VER in $LIST; do
	echo "$VER" | grep -q -E "^${FW_PLATFORM}_R_00\.07\.[0-9]+\.[0-9]+\$" || { echo "invalid firmware $VER (${FW_PLATFORM}_R_00.07.x.y expected)" >&2; exit 2; }
	MD5=$(awk -v v="$VER" '$1==v{print $2}' "$HERE/targets/$T/FIRMWARES")
	echo "$MD5" | grep -q -E '^[0-9a-f]{32}$' || { echo "$VER: no MD5 recorded in targets/$T/FIRMWARES" >&2; exit 2; }
	SHORT=$(echo "$VER" | sed 's/^[A-Z0-9]*_R_00\.0*//')          # 7.24.8
	BIN=$D/${VER}_WEBUI.bin
	[ -f "$BIN" ] || curl -fsS -o "$BIN" "https://firmware.teltonika-networks.com/$SHORT/$FW_PLATFORM/${VER}_WEBUI.bin"
	echo "$MD5  $BIN" | md5sum -c - >/dev/null || { echo "$VER: MD5 mismatch, image rejected" >&2; rm -f "$BIN"; exit 1; }
	MSYS_NO_PATHCONV=1 docker run --rm -v "$DREPO/dl/firmware:/fw" "$IMG" sh -c "
		apt-get -qq update >/dev/null 2>&1; apt-get -qq install -y squashfs-tools >/dev/null 2>&1
		python3 -c \"d=open('/fw/${VER}_WEBUI.bin','rb').read(); open('/tmp/root.sqfs','wb').write(d[d.find(b'hsqs'):])\"
		rm -rf /fw/rootfs-$VER && unsquashfs -q -no-xattrs -d /fw/rootfs-$VER /tmp/root.sqfs >/dev/null
		echo \"rootfs-$VER: \$(cat /fw/rootfs-$VER/etc/version)\""
done
