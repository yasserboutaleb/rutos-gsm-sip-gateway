#!/bin/sh
# build-ipk.sh — builds, reproducibly:
#   - gsmgw_<version>_<arch>.ipk (arch = Architecture of CONTROL/control): scripts, web page, chan_quectel driver (updated often);
#   - gsmgw-runtime_<version>_<arch>.ipk if RUNTIME_TGZ is given: the embedded Asterisk
#     runtime (out/runtime/runtime.tar.gz from the CI runtime stage), rarely updated;
#   - one WebUI archive per firmware listed in targets/<target>/FIRMWARES, containing both:
#     gsmgw_<version>_<target>_<firmware>.tar.gz.
# Usage: TARGET=<rut360|rut951> CHAN_SO=<chan_quectel.so for that target> [RUNTIME_TGZ=<runtime.tar.gz>]
#        [VERSION=x.y.z-n] sh build-ipk.sh [output_dir]       (version: version.sh by default)
# The target (targets/<target>/target.conf) gives the architecture, the RutOS platform, the model and the
# dependencies; CONTROL/control, CONTROL-runtime/control and usr/sbin/gsmgw-runtime are templates.
# OpenWrt 21.02 ipk format: tar.gz { debian-binary, control.tar.gz, data.tar.gz }.
#
# Why two packages: opkg (and the WebUI) reject a package whose Installed-Size exceeds the free space,
# WITHOUT deducting the already installed version. With the runtime (~1.8 MB) inside gsmgw, every
# upgrade would be rejected once the package is installed (~1.5 MB free). Kept separate, the runtime is
# only reinstalled when its version changes (build/runtime/VERSION); otherwise the WebUI skips it ("up to
# date"). Its own upgrade goes through thanks to "Installed-Size: 0" and the space check in its preinst.
# RUT951: gsmgw itself also declares "Installed-Size: 0" (only ~0.5 MB of flash is left once the
# runtime is installed): its preinst checks the space with an estimate of its size on the jffs2 overlay.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
OUTDIR=${1:-$HERE/../../out}
: "${CHAN_SO:?CHAN_SO required (chan_quectel.so built for the target architecture)}"
TDIR=$HERE/../../targets/${TARGET:?TARGET required: $(ls "$HERE/../../targets" | tr '\n' ' ')}
case "$TARGET" in *[!a-z0-9]*) echo "build-ipk: invalid target $TARGET" >&2; exit 1 ;; esac
[ -f "$TDIR/target.conf" ] || { echo "build-ipk: unknown target $TARGET" >&2; exit 1; }
# shellcheck source=/dev/null
. "$TDIR/target.conf"
for v in ARCH ROUTER MODEL FW_PLATFORM DEPENDS MODEM; do
	eval "[ -n \"\${$v:-}\" ]" || { echo "build-ipk: $v missing from $TDIR/target.conf" >&2; exit 1; }
done
TLT_NAME="GSM-SIP Gateway (gsmgw)"   # the model stays shown in the header of the page
# control templates: target values (sed separator | : none of these values contains one)
fill() { sed -e "s|@VERSION@|$1|" -e "s|@ARCH@|$ARCH|" -e "s|@ROUTER@|$ROUTER|" -e "s|@MODEL@|$MODEL|" \
	-e "s|@FW_PLATFORM@|$FW_PLATFORM|" -e "s|@DEPENDS@|$DEPENDS|" -e "s|@MODEM@|$MODEM|" "$2"; }
# version (docs/PLAN-REMISE-A-PLAT.md § 5.5): X.Y.Z-0 for a release tag vX.Y.Z, X.Y.Z-N.g<hash>[.dirty]
# otherwise; see version.sh. A .dirty build (uncommitted changes) is never taken for that commit.
VERSION=${VERSION:-$(sh "$HERE/version.sh")}
case "$VERSION" in [0-9]*.[0-9]*.[0-9]*-[0-9]*) ;; *) echo "build-ipk: invalid version $VERSION" >&2; exit 1 ;; esac
# runtime version: bump it on EVERY change of its content (otherwise the WebUI considers it up to date)
RTVER=$(cat "$HERE/../../build/runtime/VERSION")
EPOCH=${SOURCE_DATE_EPOCH:-$(cd "$HERE" && git log -1 --format=%ct 2>/dev/null || echo 0)}
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
T="tar --sort=name --mtime=@$EPOCH --owner=0 --group=0 --numeric-owner"
# Runtime package: timestamps of the last commit touching ITS content (not the whole repository), so that it
# stays byte-identical from one commit to the next as long as the runtime does not change (traceability).
RTEPOCH=${SOURCE_DATE_EPOCH:-$(cd "$HERE/../.." && git log -1 --format=%ct -- build/runtime package/gsmgw/CONTROL-runtime package/gsmgw/files/usr/share/gsmgw/templates/modules.conf 2>/dev/null)}
RT_T="tar --sort=name --mtime=@${RTEPOCH:-$EPOCH} --owner=0 --group=0 --numeric-owner"
mkdir -p "$OUTDIR"

# assemble <dir containing data.tar.gz and control/> <.ipk file> [tar command, $T by default]
assemble() {
	local tar="${3:-$T}"
	( cd "$1/control" && $tar -cf - . | gzip -9n > "$1/control.tar.gz" )
	echo "2.0" > "$1/debian-binary"
	( cd "$1" && $tar -cf - ./debian-binary ./control.tar.gz ./data.tar.gz | gzip -9n > "$2" )
}

# ---- gsmgw-runtime (if RUNTIME_TGZ)
RTIPK=
if [ -n "${RUNTIME_TGZ:-}" ]; then
	R=$W/rt; mkdir -p "$R/data/usr/share/gsmgw" "$R/control"
	cp "$RUNTIME_TGZ" "$R/data/usr/share/gsmgw/runtime.tar.gz"
	( cd "$R/data/usr/share/gsmgw" && sha256sum runtime.tar.gz > runtime.tar.gz.sha256 )
	fill "$RTVER" "$HERE/CONTROL-runtime/control" > "$R/control/control"
	# "Installed-Size: 0": otherwise opkg and the WebUI, which do not deduct the installed version,
	# would reject any new runtime version. The field must stay present (the WebUI adds it up).
	# The real space check is done by preinst, using the archive size.
	echo "Installed-Size: 0" >> "$R/control/control"
	sed "s/@NEW_KB@/$(( ($(wc -c < "$RUNTIME_TGZ") + 1023) / 1024 ))/" "$HERE/CONTROL-runtime/preinst" > "$R/control/preinst"
	cp "$HERE/CONTROL-runtime/postinst" "$R/control/"
	chmod 755 "$R/control/preinst" "$R/control/postinst"
	( cd "$R/data" && $RT_T --mode='u=rw,go=r,a+X' -cf - . | gzip -9n > "$R/data.tar.gz" )
	RTIPK="$OUTDIR/gsmgw-runtime_${RTVER}_${ARCH}.ipk"
	assemble "$R" "$RTIPK" "$RT_T"
	echo "$RTIPK"
fi

# ---- gsmgw
mkdir -p "$W/data" "$W/control"
cp -r "$HERE/files/." "$W/data/"
# target values: architecture of the fallback runtime mirrors, packages of that runtime
sed -i "s|@ARCH@|$ARCH|g" "$W/data/usr/sbin/gsmgw-runtime"
cp "$TDIR/bundle.manifest" "$W/data/usr/share/gsmgw/bundle.manifest"
mkdir -p "$W/data/usr/share/gsmgw/modules"
cp "$CHAN_SO" "$W/data/usr/share/gsmgw/modules/chan_quectel.so"
# Space taken on the jffs2 overlay (compressed): estimated at 1.5 x the gzip size of the files
# (jffs2 compresses page by page, less well than gzip on the whole archive). Shipped in flash.kb, so
# that the preinst of the NEXT version knows how much the installed one takes.
FLASH_KB=$(( ( $(cd "$W/data" && $T -cf - . | gzip -9n | wc -c) * 3 / 2 + 1023 ) / 1024 ))
echo "$FLASH_KB" > "$W/data/usr/share/gsmgw/flash.kb"
# target of this build, shown in the page header next to the version: model, RutOS platform (firmware
# prefix) and opkg architecture, e.g. "RUT951 (RutOS RUT9M, mipsel_24kc)", "RUT360 (RutOS RUT36X, mips_24kc)"
printf '%s (RutOS %s, %s)\n' "$MODEL" "$FW_PLATFORM" "$ARCH" > "$W/data/usr/share/gsmgw/target"
# checksums of what is shipped (traceability)
( cd "$W/data" && find . -type f ! -name SHA256SUMS | LC_ALL=C sort | xargs sha256sum ) > "$W/data/usr/share/gsmgw/SHA256SUMS"
fill "$VERSION" "$HERE/CONTROL/control" > "$W/control/control"
# embedded runtime provided: versioned dependency (otherwise: downloaded runtime only)
[ -z "$RTIPK" ] || sed -i "s/^Depends: .*/&, gsmgw-runtime (>= $RTVER)/" "$W/control/control"
# "Installed-Size: 0" (field kept: the WebUI adds it up): opkg and the WebUI do not deduct the installed
# version, and with ~0.5 MB left on the RUT951 once the runtime is installed, every upgrade would be
# refused. The real check is in preinst (estimate FLASH_KB, reserve, installed version).
echo "Installed-Size: 0" >> "$W/control/control"
sed "s/@NEW_KB@/$FLASH_KB/" "$HERE/CONTROL/preinst" > "$W/control/preinst"
cp "$HERE/CONTROL/conffiles" "$HERE/CONTROL/postinst" "$HERE/CONTROL/prerm" "$HERE/CONTROL/postrm" "$W/control/"
chmod 755 "$W/control/preinst" "$W/control/postinst" "$W/control/prerm" "$W/control/postrm"
# Modes set INSIDE the archive (Windows filesystem permissions are not reliable):
# executables 755, configuration (secrets) 600, everything else 644 / directories 755.
EXEC="./etc/init.d/gsmgw ./etc/init.d/gsmgw-api ./usr/libexec/gsmgw/api ./usr/share/gsmgw/modules/chan_quectel.so $(cd "$W/data" && ls ./usr/sbin/* | tr '\n' ' ')"
( cd "$W/data"
  $T --mode='u=rw,go=r,a+X' --exclude='./usr/sbin/*' --exclude='./etc/init.d/gsmgw' --exclude='./etc/init.d/gsmgw-api' --exclude='./usr/libexec/gsmgw/api' \
     --exclude='./usr/share/gsmgw/modules/chan_quectel.so' --exclude='./etc/config/gsmgw' -cf "$W/data.tar" .
  $T --mode=755 -rf "$W/data.tar" $EXEC
  $T --mode=600 -rf "$W/data.tar" ./etc/config/gsmgw
  gzip -9n < "$W/data.tar" > "$W/data.tar.gz" )
IPK="$OUTDIR/gsmgw_${VERSION}_${ARCH}.ipk"
assemble "$W" "$IPK"
echo "$IPK"

# Archive for the RutOS WebUI (Services > Package Manager > Upload). The Package Manager does NOT
# accept a bare .ipk: it unpacks the upload (tar -xz), reads a "main" file (Package, Version,
# Router, Firmware; tlt_name, pkg_reboot, pkg_network_restart optional), requires
# <Package>_*.ipk next to it, then runs "opkg-call --offline-install <dir>", which checks
# Router (= platform from /etc/board.json), Firmware (= /etc/version, exact match),
# Installed-Size, the version (rejected if not newer) and finally runs "opkg install".
# Format observed on RutOS 7.04.5 (/sbin/opkg-call, /usr/lib/lua/api/services/packages.lua), no longer supported.
# RutOS 7.14.5 (packages.lua, vuci/opkg_pkg.lua) additionally requires in "main":
#   ipk_file: <file.ipk>:<sha256>   (rejected with "Invalid file" without it)
# where sha256 = checksum of control.tar.gz followed by data.tar.gz; /bin/ipk-sig.sh <ipk> <sha256> only
# compares it for a Teltonika-signed package (control+data.sig), otherwise "not verified" (warning).
#   ipk_deps: <file.ipk>:<sha256> ...   (same format, space-separated): installed BEFORE
# ipk_file, in the same opkg command; a package that is already up to date is skipped.
# The archive must contain only main, an optional main.sig and the listed .ipk files (ipk_file, ipk_deps).
# Since the Firmware check is a strict equality, one
# archive is produced PER firmware listed in FIRMWARES.
# ROUTER (platform of /etc/board.json, checked by the Package Manager): targets/<target>/target.conf
CDSUM=$(cat "$W/control.tar.gz" "$W/data.tar.gz" | sha256sum | cut -d' ' -f1)
SUMS="$(sha256sum "$IPK" | cut -d' ' -f1)"
DEPS=""; FILES="main $(basename "$IPK")"
if [ -n "$RTIPK" ]; then
	DEPS="ipk_deps: $(basename "$RTIPK"):$(cat "$W/rt/control.tar.gz" "$W/rt/data.tar.gz" | sha256sum | cut -d' ' -f1)\n"
	FILES="$FILES $(basename "$RTIPK")"
	SUMS="$SUMS $(sha256sum "$RTIPK" | cut -d' ' -f1)"
fi
for FW in $(grep -v '^#' "$TDIR/FIRMWARES" | awk 'NF{print $1}'); do
	echo "$FW" | grep -q -E "^${FW_PLATFORM}_R_00\.07\.[0-9]+\.[0-9]+\$" ||{ echo "FIRMWARES: invalid version $FW (${FW_PLATFORM}_R_00.07.x.y expected)" >&2; exit 1; }
	rm -rf "$W/bundle"; mkdir "$W/bundle"
	printf "Package: gsmgw\nVersion: %s\nRouter: %s\nFirmware: %s\ntlt_name: %s\npkg_reboot: 0\npkg_network_restart: 0\n${DEPS}ipk_file: %s:%s\n" \
		"$VERSION" "$ROUTER" "$FW" "$TLT_NAME" "$(basename "$IPK")" "$CDSUM" > "$W/bundle/main"
	cp "$IPK" "$W/bundle/"
	[ -z "$RTIPK" ] || cp "$RTIPK" "$W/bundle/"
	BUNDLE="$OUTDIR/gsmgw_${VERSION}_${TARGET}_${FW}.tar.gz"
	# shellcheck disable=SC2086
	( cd "$W/bundle" && $T --mode='u=rw,go=r' -cf - $FILES | gzip -9n > "$BUNDLE" )
	echo "$BUNDLE"
	SUMS="$SUMS $(sha256sum "$BUNDLE" | cut -d' ' -f1)"
done
# last line = checksums (.ipk files, then WebUI archives): compared by the CI "package" stage
echo "$SUMS"
