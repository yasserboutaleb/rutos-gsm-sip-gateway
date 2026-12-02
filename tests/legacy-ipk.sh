#!/bin/sh
# legacy-ipk.sh — rebuilds from the git history the package rut360gw (former name of gsmgw) of a version
# deployed on the routers: its control scripts, its configuration file, its scripts and web page, without
# driver nor runtime. Used to check that gsmgw (0.4.0 and later) refuses to install over it, with the opkg
# of each firmware (tests/opkg-runtime-test.sh); the migration itself is done by gsmgw 0.3.x. What matters
# there is what the old package installs. Also writes a stand-in for the former runtime package
# rut360gw-runtime (no control script in any version, one archive file), once per output directory.
#   sh tests/legacy-ipk.sh <commit> <version> <arch> <output dir>       (on the host: needs git)
set -eu
REV=$1 VER=$2 ARCH=$3 OUT=$4
REPO=$(cd "$(dirname "$0")/.." && pwd)
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
mkdir -p "$OUT" "$W/c" "$W/d"
# "cd" rather than "git -C": under Git Bash with MSYS_NO_PATHCONV=1 (CI), git.exe does not understand /d/...
(cd "$REPO" && git archive "$REV" package/rut360gw) | tar -x -C "$W"
S=$W/package/rut360gw
# build-time placeholders only (those of the Asterisk templates are filled on the router)
sub() { sed -e "s|@VERSION@|$VER|g" -e "s|@ARCH@|$ARCH|g" -e "s|@DEPENDS@|libc|g" -e "s|@NEW_KB@|300|g" \
	-e "s|@ROUTER@|x|g" -e "s|@MODEL@|x|g" -e "s|@FW_PLATFORM@|x|g" -e "s|@MODEM@|x|g" "$1"; }
for f in "$S"/CONTROL/*; do sub "$f" > "$W/c/${f##*/}"; done
for f in preinst postinst prerm postrm; do [ -f "$W/c/$f" ] && chmod 755 "$W/c/$f"; done
sed -i -e "s/^Architecture: .*/Architecture: $ARCH/" -e "s/^Version: .*/Version: $VER/" "$W/c/control"
# as the build of every deployed version did (build-ipk.sh): dependency on the runtime package
sed -i "s/^Depends: .*/&, rut360gw-runtime (>= 18.15.1-4)/" "$W/c/control"
cp -a "$S/files/." "$W/d/"
for f in "$W"/d/usr/sbin/*; do sub "$f" > "$f.t" && cat "$f.t" > "$f" && rm -f "$f.t"; done
echo 2.0 > "$W/debian-binary"
T="tar --owner=0 --group=0 --numeric-owner"
(cd "$W/c" && $T -czf ../control.tar.gz ./*)
(cd "$W/d" && $T -czf ../data.tar.gz .)
(cd "$W" && $T -czf "$OUT/rut360gw_${VER}_${ARCH}.ipk" ./debian-binary ./control.tar.gz ./data.tar.gz)
RT=$OUT/rut360gw-runtime_18.15.1-4_${ARCH}.ipk
if [ ! -f "$RT" ]; then
	rm -rf "$W/c" "$W/d"; mkdir -p "$W/c" "$W/d/usr/share/rut360gw"
	printf 'Package: rut360gw-runtime\nVersion: 18.15.1-4\nDepends: libc\nArchitecture: %s\nInstalled-Size: 0\nDescription: stand-in for the former runtime package (migration test)\n' "$ARCH" > "$W/c/control"
	head -c 65536 /dev/zero > "$W/d/usr/share/rut360gw/runtime.tar.gz"
	(cd "$W/c" && $T -czf ../control.tar.gz ./*)
	(cd "$W/d" && $T -czf ../data.tar.gz .)
	(cd "$W" && $T -czf "$RT" ./debian-binary ./control.tar.gz ./data.tar.gz)
fi
echo "$OUT/rut360gw_${VER}_${ARCH}.ipk"
