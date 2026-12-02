#!/bin/sh
# run-local.sh — LOCAL CI for gsmgw (Docker on the workstation, no paid service), for every target
# router of targets/ (one directory per model: target.conf, FIRMWARES, inputs.sha256, bundle.manifest).
#
#   sh ci/run-local.sh                         all stages, all targets
#   sh ci/run-local.sh -t rut951 lint unit     some stages, one target (-t all: every target)
# Common stages (run once): lint unit sources secrets
# Per-target stages: fetch driver runtime package integration integration-rutos
#   fetch       downloads and VERIFIES the inputs: SDK and generic rootfs (sha256, inputs.sha256), runtime
#               bundle (sha256, bundle.manifest), RutOS images (MD5 of FIRMWARES) extracted to dl/firmware/
#   lint        shell syntax (sh -n + shellcheck at error level), Lua (luac -p), Python, web page (ci/check-webui.py: ACL, no CDN, no innerHTML)
#   unit        Lua self-test of the SMS/USSD bridge (gsmgw-sms selftest), Lua 5.1 and each target's interpreter
#   sources     vendored chan_quectel + RutOS patch -> work/
#   driver      builds chan_quectel.so in the OpenWrt 21.02.7 SDK of the target (cached Docker volume)
#   runtime     embedded runtime: Asterisk and pjproject WITHOUT OpenSSL (VOL_RT volume of the target),
#               assembled and checked against each firmware of the target -> out/<target>/runtime/runtime.tar.gz
#   package     builds the .ipk files (gsmgw, gsmgw-runtime) TWICE: sha256 must be identical
#   integration QEMU bench: package installed, configuration generated, SIP and GSM calls (simulated modem),
#               generic OpenWrt rootfs (or the first RutOS rootfs of the target) + downloaded (fallback) runtime;
#               integration-rutos: each RutOS rootfs of the target + embedded runtime, then opkg space checks.
#               Run both together: integration-rutos reuses the packages copied by integration.
#   secrets     searches tracked files for sensitive patterns: the file named by
#               GSMGW_SECRET_PATTERNS if set and readable, otherwise ci/secret-patterns.txt
#               (one extended regex per line, no comments or blank lines)
# Outputs: out/<target>/ (packages, driver, runtime, ci/ reports). Exit code = number of failed stages.
# Never run two CI at the same time on the same Docker volumes (VOL_SDK, VOL_RT of each target.conf).
set -u
REPO=$(cd "$(dirname "$0")/.." && pwd)
# path usable by Docker (Windows/Git Bash: D:/...; Linux: unchanged)
DREPO=$( (cd "$REPO" && pwd -W) 2>/dev/null || echo "$REPO")
export MSYS_NO_PATHCONV=1
# one image for every target (Debian, qemu-user-static: mips and mipsel, lua5.1 and luajit)
IMG=gsmgw-ci
export IMG
ALL_TARGETS=$(ls "$REPO/targets" | while read -r t; do [ -f "$REPO/targets/$t/target.conf" ] && echo "$t"; done | tr '\n' ' ')
TARGETS=${TARGETS:-$ALL_TARGETS}
if [ "${1:-}" = -t ]; then
	[ -n "${2:-}" ] || { echo "-t: target expected ($ALL_TARGETS or all)"; exit 99; }
	[ "$2" = all ] && TARGETS=$ALL_TARGETS || TARGETS=$2
	shift 2
fi
for t in $TARGETS; do
	case " $ALL_TARGETS " in *" $t "*) ;; *) echo "unknown target: $t (targets: $ALL_TARGETS)"; exit 99 ;; esac
done
STAGES=${*:-fetch lint unit sources driver runtime package integration integration-rutos secrets}
MIRROR=https://downloads.openwrt.org/releases
RESULTS=""; FAILS=0; DONE=" "
step() { printf '\n===== %s =====\n' "$1"; }
ok() { RESULTS="$RESULTS\nPASS  $1"; }
ko() { RESULTS="$RESULTS\nFAIL  $1"; FAILS=$((FAILS+1)); }
drun() { docker run --rm -v "$DREPO":/repo "$@"; }
fetch_one() { # $1 sha256  $2 url  $3 destination
	if [ -f "$3" ] && [ "$(sha256sum "$3" | cut -d' ' -f1)" = "$1" ]; then return 0; fi
	mkdir -p "$(dirname "$3")"
	# curl is run INSIDE the target directory: under Git Bash with MSYS_NO_PATHCONV=1, curl.exe (native
	# Windows) does not understand a /d/... path (same pitfall as "git -C")
	( cd "$(dirname "$3")" && curl -s -f -L -o "$(basename "$3").part" "$2" ) &&
		[ "$(sha256sum "$3.part" | cut -d' ' -f1)" = "$1" ] && mv "$3.part" "$3" && return 0
	rm -f "$3.part"; echo "download/verification failed: $2" >&2; return 1
}
firmwares() { grep -v '^#' "$REPO/targets/$1/FIRMWARES" | awk 'NF{print $1}'; }

docker image inspect $IMG >/dev/null 2>&1 || docker build -q -t $IMG "$DREPO/ci" >/dev/null || { echo "cannot build the CI image"; exit 99; }
echo "targets: $TARGETS"

for T in $TARGETS; do
# shellcheck source=/dev/null
. "$REPO/targets/$T/target.conf"
O=$REPO/out/$T; DO=$DREPO/out/$T
mkdir -p "$O/ci" "$REPO/dl/bundle/$ARCH" "$REPO/dl/firmware"
# passed to the build and bench containers
TENV="-e TARGET=$T -e MODEL=$MODEL -e FW_PLATFORM=$FW_PLATFORM -e ARCH=$ARCH -e TOOLCHAIN=$TOOLCHAIN -e CROSS=$CROSS -e SDK_FILE=$SDK_FILE -e QEMU_ARCH=$QEMU_ARCH -e PKG_ARCH=$ARCH -e LUA=$LUA"
for s in $STAGES; do
case $s in lint|unit|sources|secrets) case "$DONE" in *" $s "*) continue ;; esac; DONE="$DONE$s " ;; esac
case $s in
fetch)
	step "[$T] fetch: verified inputs"
	r=0
	grep -v '^#' "$REPO/targets/$T/inputs.sha256" | while read -r sha rel; do
		[ -n "$sha" ] && { fetch_one "$sha" "$MIRROR/$rel" "$REPO/dl/$(basename "$rel")" || exit 1; }
	done || r=1
	grep -v '^#' "$REPO/targets/$T/bundle.manifest" | while read -r sha rel _; do
		[ -n "$sha" ] && { fetch_one "$sha" "$MIRROR/21.02.0/packages/$ARCH/$rel" "$REPO/dl/bundle/$ARCH/$(basename "$rel")" || exit 1; }
	done || r=1
	# RutOS images of the target (MD5 recorded in FIRMWARES), extracted once for the runtime check and the bench
	for fw in $(firmwares "$T"); do
		[ -f "$REPO/dl/firmware/rootfs-$fw/etc/version" ] || sh "$REPO/build/extract-rutos-rootfs.sh" "$T" "$fw" || r=1
	done
	[ $r = 0 ] && ok "[$T] fetch ($(ls "$REPO/dl/bundle/$ARCH" | wc -l) runtime packages, SDK, $(firmwares "$T" | wc -l) RutOS rootfs)" || ko "[$T] fetch"
	;;
lint)
	step "lint"
	# list of scripts computed on the host: in a Git worktree, the .git file points to a Windows path
	# (D:/.../.git/worktrees/...), "git ls-files" fails in the container, the list is empty and the
	# lint used to pass without checking anything
	SH_FILES=$(cd "$REPO" && git ls-files "*.sh" | grep -v "^third_party/" | tr '\n' ' ')
	if [ -z "$SH_FILES" ]; then echo "no .sh script found (git ls-files)"; ko lint; continue; fi
	# renaming rut360gw -> gsmgw (P4): the former name only where gsmgw refuses to install over it (preinst,
	# since 0.4.0) and in the runtime package, unchanged since 0.3.0 (Provides/Replaces). In any form:
	# "[r]ut360gw-sms" (escaped for grep) slipped through the renaming, and the page showed the running SMS
	# bridge as stopped (lab RUT360, 2026-12-01)
	left=$(cd "$REPO" && git grep -n -i -E "ut360gw|rut360sms|gsm-rut360" -- package/gsmgw scripts | grep -v -E "^package/gsmgw/CONTROL/preinst:|^package/gsmgw/CONTROL-runtime/control:|^scripts/releve-rut951.sh:" || true)
	if [ -n "$left" ]; then echo "former name rut360gw left in the package or the scripts:"; echo "$left"; ko lint; continue; fi
	echo "$(echo $SH_FILES | wc -w) .sh scripts"
	if drun -e SH_FILES="$SH_FILES" $IMG sh -c '
		cd /repo; e=0
		for f in $SH_FILES targets/*/target.conf package/gsmgw/files/etc/init.d/gsmgw package/gsmgw/files/etc/init.d/gsmgw-api $(ls package/gsmgw/files/usr/sbin/* | grep -v -E "gsmgw-(sms|ubusd)") package/gsmgw/CONTROL/preinst package/gsmgw/CONTROL/postinst package/gsmgw/CONTROL/prerm package/gsmgw/CONTROL/postrm package/gsmgw/CONTROL-runtime/preinst package/gsmgw/CONTROL-runtime/postinst package/gsmgw/files/usr/libexec/gsmgw/api; do
			sh -n "$f" || { echo "syntax: $f"; e=1; }
		done
		shellcheck -S error -s sh $(printf "%s\n" $SH_FILES | grep -v "^tests/run-qemu-test.sh$") targets/*/target.conf $(ls package/gsmgw/files/usr/sbin/* | grep -v -E "gsmgw-(sms|ubusd)") package/gsmgw/files/usr/libexec/gsmgw/api || e=1
		shellcheck -S error -s bash tests/run-qemu-test.sh || e=1
		luac5.1 -p package/gsmgw/files/usr/sbin/gsmgw-sms package/gsmgw/files/usr/sbin/gsmgw-ubusd package/gsmgw/files/usr/lib/lua/api/services/gsmgw.lua tests/api-module-test.lua || e=1
		python3 -m py_compile tests/fake_eg06.py tests/fake_audio.py tests/fake_registrar.py tests/webui-relay.py tests/sip_client.py build/runtime/assemble.py build/runtime/prune.py build/bundle-manifest.py || e=1
		python3 ci/check-webui.py || e=1
		exit $e'; then ok lint; else ko lint; fi
	;;
unit)
	step "unit: Lua self-test"
	# with Lua 5.1 AND with the interpreter behind /usr/bin/lua of each target (LUA, target.conf):
	# RutOS 7.24 (RUT951) ships LuaJIT 2.1 instead of Lua 5.1
	LUAS=$(for t in $ALL_TARGETS; do sed -n 's/^LUA=//p' "$REPO/targets/$t/target.conf"; done; echo lua5.1)
	mkdir -p "$REPO/out/ci"
	for l in $(printf '%s\n' $LUAS | sort -u); do
		if drun $IMG "$l" /repo/package/gsmgw/files/usr/sbin/gsmgw-sms selftest | tee "$REPO/out/ci/unit-$l.txt" | tail -3 && grep -q "Result: OK" "$REPO/out/ci/unit-$l.txt"
		then ok "unit $l ($(grep -c ^PASS "$REPO/out/ci/unit-$l.txt") tests)"; else ko "unit $l"; fi
		# WebUI API module: base64 decoding of the page arguments
		if drun $IMG "$l" /repo/tests/api-module-test.lua /repo/package/gsmgw/files/usr/lib/lua/api/services/gsmgw.lua | tee "$REPO/out/ci/unit-api-$l.txt" | tail -1 && grep -q "Result: OK" "$REPO/out/ci/unit-api-$l.txt"
		then ok "unit $l: API module"; else ko "unit $l: API module"; fi
	done
	# package version (version.sh): on the host, which has git (throw-away repository in a temporary folder)
	if sh "$REPO/tests/version-test.sh" > "$REPO/out/ci/unit-version.txt" 2>&1 && grep -q "Result: OK" "$REPO/out/ci/unit-version.txt"
	then ok "unit: package version ($(grep -c ^PASS "$REPO/out/ci/unit-version.txt") tests)"; else ko "unit: package version (see out/ci/unit-version.txt)"; fi
	;;
sources)
	step "sources: chan_quectel + RutOS patch"
	if drun $IMG sh /repo/build/prepare-sources.sh /repo/work/chan_quectel >/dev/null; then ok sources; else ko sources; fi
	;;
driver)
	step "[$T] driver: chan_quectel.so (OpenWrt 21.02.7 SDK, $VOL_SDK volume)"
	[ -d "$REPO/work/chan_quectel" ] || { ko "[$T] driver (work/chan_quectel missing: run the sources stage)"; continue; }
	if docker run --rm $TENV -v "$VOL_SDK":/sdk -v "$DREPO/dl":/dl:ro -v "$DREPO/build":/scripts:ro \
		-v "$DREPO/work/chan_quectel":/src:ro -v "$DREPO/build/pkg":/pkg:ro -v "$DO":/out -v "$DREPO/tests":/tests:ro $IMG sh -c '
		set -e
		[ -f /sdk/.extracted ] || { tar -C /sdk --strip-components=1 -xJf "/dl/$SDK_FILE"; touch /sdk/.extracted; }
		chown -R builder /sdk
		[ -d /sdk/feeds/telephony ] || su builder -c "cd /sdk && ./scripts/feeds update base packages telephony >/dev/null && ./scripts/feeds install -a -p telephony >/dev/null && ./scripts/feeds install alsa-lib libsqlite3 >/dev/null"
		su builder -c "bash /scripts/build-chan.sh" | tail -1
		cd /tmp && tar -xzOf "$(ls /sdk/bin/packages/$ARCH/base/asterisk-chan-quectel_*.ipk | head -1)" ./data.tar.gz | tar -xz
		cp usr/lib/asterisk/modules/chan_quectel.so /out/chan_quectel.so
		# TEST shims for the QEMU bench (never installed on the router)
		for s in tiocexcl ifaddrs; do
			STAGING_DIR=/sdk/staging_dir /sdk/staging_dir/$TOOLCHAIN/bin/${CROSS}gcc -shared -fPIC -Os -o /out/${s}_shim.so /tests/qemu-shim/${s}_shim.c
		done
		sha256sum /out/chan_quectel.so'; then ok "[$T] driver ($(sha256sum "$O/chan_quectel.so" | cut -c1-12)…)"; else ko "[$T] driver"; fi
	;;
runtime)
	# Asterisk and pjproject WITHOUT OpenSSL, built in a separate SDK volume ($VOL_RT: the
	# driver is still built against the official Asterisk, the one of the downloaded fallback runtime),
	# then assembled with the official bundle dependencies and the stubs. BLOCKING check: every
	# dependency and every symbol resolved, for each firmware of the target (extracted rootfs).
	step "[$T] runtime: embedded runtime (Asterisk without OpenSSL, $VOL_RT volume)"
	[ -f "$O/chan_quectel.so" ] || { ko "[$T] runtime (chan_quectel.so missing: run the driver stage)"; continue; }
	RF=""; miss=""
	for fw in $(firmwares "$T"); do
		if [ -f "$REPO/dl/firmware/rootfs-$fw/etc/version" ]; then RF="$RF --rootfs /repo/dl/firmware/rootfs-$fw"; else miss="$miss $fw"; fi
	done
	[ -z "$miss" ] && [ -n "$RF" ] || { ko "[$T] runtime (rootfs not extracted:$miss; run the fetch stage)"; continue; }
	rm -rf "$O/runtime"; mkdir -p "$O/runtime/build"
	# timestamp of the archive's files: that of the last commit touching the runtime (reproducible archive)
	EPOCH=$(cd "$REPO" && git log -1 --format=%ct -- build/runtime package/gsmgw/files/usr/share/gsmgw/templates/modules.conf 2>/dev/null)
	if docker run --rm $TENV -v "$VOL_RT":/sdk -v "$DREPO/dl":/dl:ro -v "$DREPO/build/runtime":/rt:ro \
		-v "$DO/runtime/build":/out $IMG sh -c '
		set -e
		[ -f /sdk/.extracted ] || { tar -C /sdk --strip-components=1 -xJf "/dl/$SDK_FILE"; touch /sdk/.extracted; }
		chown -R builder /sdk /out
		[ -d /sdk/feeds/telephony ] || su builder -c "cd /sdk && ./scripts/feeds update base packages telephony >/dev/null && ./scripts/feeds install -a -p telephony >/dev/null"
		su builder -c "ARCH=$ARCH TOOLCHAIN=$TOOLCHAIN CROSS=$CROSS bash /rt/build.sh"' &&
		drun $IMG python3 -I /repo/build/runtime/assemble.py --ipk "/repo/out/$T/runtime/build/ipk" --bundle "/repo/dl/bundle/$ARCH" \
			--stubs "/repo/out/$T/runtime/build/stubs" --chan "/repo/out/$T/chan_quectel.so" \
			--modules /repo/package/gsmgw/files/usr/share/gsmgw/templates/modules.conf $RF \
			--out "/repo/out/$T/runtime/runtime.tar.gz" --report "/repo/out/$T/runtime/runtime.txt" --epoch "${EPOCH:-0}"
	then ok "[$T] runtime ($(( $(wc -c < "$O/runtime/runtime.tar.gz") / 1024 )) KiB gzip, $(sha256sum "$O/runtime/runtime.tar.gz" | cut -c1-12)…)"
	else ko "[$T] runtime (see out/$T/runtime/runtime.txt and /sdk/build-runtime.log in the volume)"; fi
	;;
package)
	step "[$T] package: reproducible build"
	[ -f "$O/chan_quectel.so" ] || { ko "[$T] package (chan_quectel.so missing: run the driver stage)"; continue; }
	[ -f "$O/runtime/runtime.tar.gz" ] || { ko "[$T] package (out/$T/runtime/runtime.tar.gz missing: run the runtime stage)"; continue; }
	A=$(TARGET=$T CHAN_SO="$O/chan_quectel.so" RUNTIME_TGZ="$O/runtime/runtime.tar.gz" sh "$REPO/package/gsmgw/build-ipk.sh" "$O" | tail -1)
	B=$(TARGET=$T CHAN_SO="$O/chan_quectel.so" RUNTIME_TGZ="$O/runtime/runtime.tar.gz" sh "$REPO/package/gsmgw/build-ipk.sh" "$O" | tail -1)
	echo "build 1: $A"; echo "build 2: $B"
	if [ -n "$A" ] && [ "$A" = "$B" ]; then ok "[$T] package reproducible (${A%"${A#????????????}"}…)"; else ko "[$T] package (sha256 differ)"; fi
	;;
integration)
	# generic OpenWrt rootfs + FALLBACK runtime (the downloaded official .ipk files)
	step "[$T] integration: QEMU bench (packages, downloaded runtime, SIP client, simulated modem)"
	ls "$O"/gsmgw_*_${ARCH}.ipk "$O"/gsmgw-runtime_*_${ARCH}.ipk >/dev/null 2>&1 || { ko "[$T] integration (packages missing)"; continue; }
	rm -rf "$O"/ci/qemu*; mkdir -p "$O/ci/qemu"
	# a single copy of each package in the mounted directory: the most recent one
	mkdir -p "$O/ci/ipk" && rm -f "$O"/ci/ipk/*.ipk "$O"/ci/ipk/*.so
	cp "$(ls -t "$O"/gsmgw_*_${ARCH}.ipk | head -1)" "$(ls -t "$O"/gsmgw-runtime_*_${ARCH}.ipk | head -1)" \
		"$O/tiocexcl_shim.so" "$O/ifaddrs_shim.so" "$O/ci/ipk/"
	# rut360gw (former name) at the versions deployed on routers of this model, rebuilt from the git
	# history: the opkg bench checks that gsmgw refuses to install over them (integration-rutos stage)
	rm -rf "$O/ci/ipk/legacy"
	for l in ${LEGACY:-}; do
		sh "$REPO/tests/legacy-ipk.sh" "${l%%=*}" "${l#*=}" "$ARCH" "$O/ci/ipk/legacy" >/dev/null || echo "legacy package ${l} could not be rebuilt"
	done
	# without a generic rootfs for this architecture (GENERIC_ROOTFS empty: no malta/le for 21.02), the
	# fallback runtime is tested on the first RutOS rootfs of the target
	GEN=""
	if [ -z "$GENERIC_ROOTFS" ]; then
		fw=$(firmwares "$T" | head -1)
		[ -f "$REPO/dl/firmware/rootfs-$fw/etc/version" ] || { ko "[$T] integration (no generic rootfs and rootfs-$fw not extracted)"; continue; }
		GEN="-e ROOTFS_DIR=/fw/rootfs-$fw -v $DREPO/dl/firmware:/fw:ro"
	fi
	# shellcheck disable=SC2086
	docker run --rm --privileged $TENV -e BENCH_RUNTIME=bundle $GEN -v "$DREPO":/repo:ro -v "$DREPO/dl":/dl:ro -v "$DO/ci/ipk":/ipk:ro \
		-v "$DO/ci/qemu":/res $IMG bash /repo/tests/run-qemu-test.sh > "$O/ci/integration.txt" 2>&1
	grep -E "^(package|runtime|PASS|FAIL|SKIP|Result)" "$O/ci/integration.txt"
	# success only if the bench explicitly reports 0 failures
	if grep -q -E "^Result: [0-9]+ PASS / 0 FAIL$" "$O/ci/integration.txt"
	then ok "[$T] integration ($(grep -c ^PASS "$O/ci/integration.txt") checks)"; else ko "[$T] integration (see out/$T/ci/integration.txt and out/$T/ci/qemu/)"; fi
	;;
integration-rutos)
	# same bench, but on the REAL filesystem of each RutOS firmware of the target (that firmware's musl
	# libc, busybox, opkg...), with the EMBEDDED runtime (the service's normal path)
	step "[$T] integration-rutos: QEMU bench on the RutOS rootfs of the target (embedded runtime)"
	[ -f "$O/ci/ipk/tiocexcl_shim.so" ] || { ko "[$T] integration-rutos (run the integration stage first)"; continue; }
	for fw in $(firmwares "$T"); do
		[ -f "$REPO/dl/firmware/rootfs-$fw/etc/version" ] || { ko "[$T] integration-rutos $fw (rootfs not extracted: run the fetch stage)"; continue; }
		mkdir -p "$O/ci/qemu-$fw"
		docker run --rm --privileged $TENV -e ROOTFS_DIR="/fw/rootfs-$fw" -v "$DREPO":/repo:ro -v "$DREPO/dl":/dl:ro \
			-v "$DREPO/dl/firmware":/fw:ro -v "$DO/ci/ipk":/ipk:ro -v "$DO/ci/qemu-$fw":/res $IMG \
			bash /repo/tests/run-qemu-test.sh > "$O/ci/integration-$fw.txt" 2>&1
		grep -E "^(rootfs|package|runtime|bundle|PASS|FAIL|SKIP|Result)" "$O/ci/integration-$fw.txt"
		if grep -q -E "^Result: [0-9]+ PASS / 0 FAIL$" "$O/ci/integration-$fw.txt"
		then ok "[$T] integration $fw ($(grep -c ^PASS "$O/ci/integration-$fw.txt") checks)"; else ko "[$T] integration $fw (see out/$T/ci/integration-$fw.txt)"; fi
		# space checks (runtime and gsmgw: Installed-Size 0 + preinst), uninstall, with this firmware's opkg
		mkdir -p "$O/ci/opkg-$fw"
		docker run --rm --privileged $TENV -v "$DREPO/dl/firmware/rootfs-$fw":/fw:ro -v "$DO/ci/ipk":/ipk:ro \
			-v "$DO/ci/opkg-$fw":/res -v "$DREPO/tests":/t:ro $IMG bash /t/opkg-runtime-test.sh > "$O/ci/opkg-$fw.txt" 2>&1
		grep -E "^(PASS|FAIL|Result)" "$O/ci/opkg-$fw.txt"
		if grep -q -E "^Result: [0-9]+ PASS / 0 FAIL$" "$O/ci/opkg-$fw.txt"
		then ok "[$T] opkg $fw: space checks and uninstall ($(grep -c ^PASS "$O/ci/opkg-$fw.txt") scenarios)"; else ko "[$T] opkg $fw (see out/$T/ci/opkg-$fw.txt)"; fi
	done
	;;
secrets)
	step "secrets"
	# Pattern source: GSMGW_SECRET_PATTERNS (e.g. a private list kept outside the repository) when
	# set and readable, otherwise the generic built-in list ci/secret-patterns.txt (private keys,
	# WireGuard/age keys, literal passwords in UCI/Asterisk files, cloud tokens).
	P=${GSMGW_SECRET_PATTERNS:-}
	if [ -n "$P" ] && [ -r "$P" ] && [ -s "$P" ]; then
		P=$(cd "$(dirname "$P")" && pwd)/$(basename "$P")   # absolute: grep runs from the repository root
		SRC="GSMGW_SECRET_PATTERNS"; ALLOW='^$'
	else
		[ -n "$P" ] && echo "GSMGW_SECRET_PATTERNS=$P is not a readable non-empty file: using the built-in list"
		P="$REPO/ci/secret-patterns.txt"; SRC="built-in list"
		# built-in list only: obvious test fixtures and @PLACEHOLDER@ templates are not secrets
		ALLOW="'(test|example|dummy|changeme)[^']*'"
	fi
	echo "patterns: $P ($SRC)"
	[ -s "$P" ] || { ko "secrets (pattern file $P missing)"; continue; }
	hits=$(cd "$REPO" && git ls-files -z | xargs -0 grep -I -n -E -f "$P" 2>/dev/null | grep -v '^third_party/' | grep -v -E "$ALLOW" | cut -d: -f1 | sort -u)
	if [ -z "$hits" ]; then ok "secrets ($SRC)"; else echo "$hits"; ko "secrets ($(echo "$hits" | wc -l) file(s))"; fi
	;;
*) echo "unknown stage: $s"; ko "$s" ;;
esac; done
done

printf '\n===== Summary =====%b\n' "$RESULTS"
exit $FAILS
