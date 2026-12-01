#!/bin/bash
# opkg-runtime-test.sh — free-space check of the gsmgw-runtime package with the RutOS FIRMWARE's
# own opkg, under qemu-mips or qemu-mipsel (started by ci/run-local.sh, integration-rutos step).
# The package declares "Installed-Size: 0" and its preinst does the real check. Each scenario has its
# own tmpfs root, sized to leave the desired free space (under qemu-user, df does not see mounts made
# below the chroot root; it does see the root itself). Checks are run INSIDE the chroot (the RutOS
# rootfs contains absolute links).
# Container --privileged. Mounts: /fw (RutOS rootfs, read-only), /ipk (packages), /res (output)
set -u
apt-get update -qq >/dev/null 2>&1; apt-get install -y -qq qemu-user-static >/dev/null 2>&1
# target (targets/<target>/target.conf, passed by ci/run-local.sh): RUT360 values by default
QEMU_ARCH=${QEMU_ARCH:-mips}; PKG_ARCH=${PKG_ARCH:-mips_24kc}; LUA=${LUA:-lua5.1}
# binfmt_misc: lets the rootfs' MIPS sh start other MIPS binaries (uci, grep...).
# Flag F = qemu loaded at registration time, hence usable inside the chroot. Idempotent; stays
# active in the Docker VM until it restarts (Docker Desktop only registers mips64).
# Official qemu masks, widened to accept EI_ABIVERSION=1 (OpenWrt MIPS binaries) and ET_EXEC/ET_DYN (PIE).
binfmt() {
	mount -t binfmt_misc binfmt_misc /proc/sys/fs/binfmt_misc 2>/dev/null
	[ -e "/proc/sys/fs/binfmt_misc/qemu-$QEMU_ARCH" ] && echo -1 > "/proc/sys/fs/binfmt_misc/qemu-$QEMU_ARCH"
	case $QEMU_ARCH in
	mips) echo ':qemu-mips:M::\x7fELF\x01\x02\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00\x08:\xff\xff\xff\xff\xff\xff\xff\x00\xfe\xff\xff\xff\xff\xff\xff\xff\xff\xfe\xff\xff:/usr/bin/qemu-mips-static:F' ;;
	mipsel) echo ':qemu-mipsel:M::\x7fELF\x01\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00\x08\x00:\xff\xff\xff\xff\xff\xff\xff\x00\xfe\xff\xff\xff\xff\xff\xff\xff\xfe\xff\xff\xff:/usr/bin/qemu-mipsel-static:F' ;;
	*) echo "unsupported QEMU_ARCH: $QEMU_ARCH" >&2; return 1 ;;
	esac > /proc/sys/fs/binfmt_misc/register
	[ -e "/proc/sys/fs/binfmt_misc/qemu-$QEMU_ARCH" ] || { echo "binfmt qemu-$QEMU_ARCH unavailable"; return 1; }
}
binfmt || exit 1
RT=$(ls /ipk/gsmgw-runtime_*_${PKG_ARCH}.ipk | head -1)
NEW=$(tar -xzOf "$RT" ./control.tar.gz | tar -xzO ./preinst | sed -n 's/^NEW_KB=//p')
V=$(tar -xzOf "$RT" ./control.tar.gz | tar -xzO ./control | sed -n 's/^Version: //p')
V99=${V%-*}-99
# next version (same content) for the upgrade test
W=$(mktemp -d); (cd $W && tar -xzf "$RT" && mkdir c && tar -xzf control.tar.gz -C c && sed -i "s/^Version: .*/Version: $V99/" c/control \
	&& (cd c && tar -czf ../control.tar.gz ./*) && tar -czf /tmp/rt99.ipk ./debian-binary ./control.tar.gz ./data.tar.gz)
R=/r; mkdir -p $R
# new root: RutOS rootfs + exactly $1 KB free
root() {
	umount $R/proc 2>/dev/null; umount $R 2>/dev/null
	mount -t tmpfs -o size=200m tmpfs $R && cp -a /fw/. $R/ && cp /usr/bin/qemu-${QEMU_ARCH}-static $R/usr/bin/
	cp "$RT" $R/tmp/rt2.ipk; cp /tmp/rt99.ipk $R/tmp/; mkdir -p $R/tmp/opkg-lists $R/var/lock
	printf 'dest t /\nlists_dir ext /tmp/opkg-lists\narch all 1\narch noarch 1\narch %s 10\n' "$PKG_ARCH" > $R/tmp/opkg-t.conf
	mount -t proc proc $R/proc
	used=$(df -k $R | tail -1 | awk '{print $3}'); mount -o remount,size=$((used + $1))k $R
}
OP() { chroot $R /bin/opkg -f /tmp/opkg-t.conf -d t install "$1" > "/res/$2.out" 2>&1; echo $?; }
inr() { chroot $R /bin/sh -c "$1"; }
AR=/usr/share/gsmgw/runtime.tar.gz
# INSTALLED version (a "not-installed" entry left behind by a rejection does not count)
st() { inr "opkg -f /tmp/opkg-t.conf status gsmgw-runtime" 2>/dev/null | awk '/^Version:/ {v=$2} /^Status:.* installed/ && !/not-installed/ {print v}'; }
sum() { inr "sha256sum $AR 2>/dev/null" | cut -c1-16; }
libre() { df -k $R | tail -1 | awk '{print $4}'; }
P=0; F=0; ck() { if [ "$2" = ok ]; then echo "PASS  $1"; P=$((P+1)); else echo "FAIL  $1 ($2)"; F=$((F+1)); fi; }
echo "package $V, archive $NEW KB"

root $((NEW + 100)); l=$(libre); r=$(OP /tmp/rt2.ipk 1)
res=ok; [ "$r" != 0 ] || res="opkg rc=0"; grep -q 'not enough flash space' /res/1.out || res="$res, no message"
inr "test -e $AR" && res="$res, archive written"; [ -z "$(st)" ] || res="$res, state $(st)"
ck "first install, $l KB free: rejected by preinst, nothing written" "$res"

root $((NEW + 700)); l=$(libre); r=$(OP /tmp/rt2.ipk 2)
res=ok; [ "$r" = 0 ] || res="opkg rc=$r"; inr "test -s $AR" || res="$res, archive missing"; [ "$(st)" = "$V" ] || res="$res, state $(st)"
ck "first install, $l KB free: accepted" "$res"

l=$(libre); r=$(OP /tmp/rt99.ipk 3)
res=ok; [ "$r" = 0 ] || res="opkg rc=$r"; inr "test -s $AR" || res="$res, archive missing"; [ "$(st)" = "$V99" ] || res="$res, state $(st)"
ck "upgrade, $l KB free: accepted thanks to the old archive" "$res"
echo "   free after the upgrade: $(libre) KB"

root $((NEW + 300)); OP /tmp/rt2.ipk 4 >/dev/null; l=$(libre); s0=$(sum); r=$(OP /tmp/rt99.ipk 5)
res=ok; [ -n "$s0" ] || res="old version not installed"; [ "$r" != 0 ] || res="$res, opkg rc=0"
grep -q 'not enough flash space' /res/5.out || res="$res, no message"; [ "$(st)" = "$V" ] || res="$res, state $(st)"; [ "$(sum)" = "$s0" ] || res="$res, archive modified"
ck "upgrade, $l KB free: rejected, old version intact" "$res"

grep -h 'not enough flash space\|Aborting' /res/1.out /res/5.out | head -4

# ---- order of the package versions (package/gsmgw/version.sh, plan § 5.5) for THIS firmware's opkg,
# which decides whether the WebUI takes an archive as an upgrade: last build of the old numbering
# (r<commit count>), release, uncommitted build, development builds (N commits after the tag), next release
res=ok; prev=
for v in 0.2.3-r174.g0fcc0d0 0.3.0-0 0.3.0-0.g1234567.dirty 0.3.0-1.gabcdef0 0.3.0-1.gabcdef0.dirty 0.3.0-2.g0123456 0.3.0-10.gfedcba9 0.3.1-0 0.10.0-0; do
	[ -z "$prev" ] || chroot $R /bin/opkg compare-versions "$prev" '<<' "$v" || res="$res, $prev not before $v"
	prev=$v
done
ck "package versions ordered by the firmware's opkg (release X.Y.Z-0 < X.Y.Z-N.g<hash>[.dirty] < next release)" "$res"

# ---- gsmgw itself (RUT951: ~0.5 MB of flash left once the runtime is installed): "Installed-Size: 0"
# and a preinst that checks the space with the estimate shipped in flash.kb. tmpfs does not compress
# (jffs2 does): the "accepted" scenarios leave room for the raw size of the files.
GW=$(ls /ipk/gsmgw_*_${PKG_ARCH}.ipk 2>/dev/null | head -1)
if [ -n "$GW" ]; then
	GNEW=$(tar -xzOf "$GW" ./control.tar.gz | tar -xzO ./preinst | sed -n 's/^NEW_KB=//p')
	GV=$(tar -xzOf "$GW" ./control.tar.gz | tar -xzO ./control | sed -n 's/^Version: //p')
	GIS=$(tar -xzOf "$GW" ./control.tar.gz | tar -xzO ./control | sed -n 's/^Installed-Size: //p')
	GV99=${GV%.g*}9.g0
	W2=$(mktemp -d); (cd $W2 && tar -xzf "$GW" && mkdir c && tar -xzf control.tar.gz -C c && sed -i "s/^Version: .*/Version: $GV99/" c/control \
		&& (cd c && tar -czf ../control.tar.gz ./*) && tar -czf /tmp/gw99.ipk ./debian-binary ./control.tar.gz ./data.tar.gz \
		&& sed -i "s/^Version: .*/Version: ${GV%.g*}99.g0/" c/control && (cd c && tar -czf ../control.tar.gz ./*) \
		&& tar -czf /tmp/gw999.ipk ./debian-binary ./control.tar.gz ./data.tar.gz)
	echo "package $GV, estimate $GNEW KB, Installed-Size $GIS"
	SO=/usr/share/gsmgw/modules/chan_quectel.so
	gst() { inr "opkg -f /tmp/opkg-t.conf status gsmgw" 2>/dev/null | awk '/^Version:/ {v=$2} /^Status:.* installed/ && !/not-installed/ {print v}'; }
	# leave exactly $1 KB free on the current root
	leave() { used=$(df -k $R | tail -1 | awk '{print $3}'); mount -o remount,size=$((used + $1))k $R; }
	GOP() { chroot $R /usr/bin/env GSMGW_NO_RESTART=1 /bin/opkg -f /tmp/opkg-t.conf -d t install "$1" > "/res/$2.out" 2>&1; echo $?; }
	# every package copied in first: the scenarios then leave an exact free space
	root 4000; OP /tmp/rt2.ipk 6 >/dev/null; cp "$GW" $R/tmp/gw.ipk; cp /tmp/gw99.ipk /tmp/gw999.ipk $R/tmp/
	ck "gsmgw declares Installed-Size: 0" "$([ "$GIS" = 0 ] && echo ok || echo "Installed-Size $GIS")"
	leave $((GNEW + 64)); l=$(libre); r=$(GOP /tmp/gw.ipk 7)
	res=ok; [ "$r" != 0 ] || res="opkg rc=0"; grep -q 'not enough flash space' /res/7.out || res="$res, no message"
	inr "test -e $SO" && res="$res, files written"; [ -z "$(gst)" ] || res="$res, state $(gst)"
	ck "gsmgw first install, $l KB free (estimate $GNEW KB + reserve): rejected by preinst, nothing written" "$res"
	leave 1200; l=$(libre); r=$(GOP /tmp/gw.ipk 8)
	res=ok; [ "$r" = 0 ] || res="opkg rc=$r"; inr "test -s $SO" || res="$res, driver missing"; [ "$(gst)" = "$GV" ] || res="$res, state $(gst)"
	ck "gsmgw first install, $l KB free: accepted" "$res"
	leave 300; l=$(libre); r=$(GOP /tmp/gw99.ipk 9)
	res=ok; [ "$r" = 0 ] || res="opkg rc=$r"; inr "test -s $SO" || res="$res, driver missing"; [ "$(gst)" = "$GV99" ] || res="$res, state $(gst)"
	ck "gsmgw upgrade, $l KB free: accepted thanks to the installed version (flash.kb)" "$res"
	# a newer version again (opkg refuses a downgrade anyway)
	leave 100; l=$(libre); s0=$(inr "sha256sum $SO" | cut -c1-16); r=$(GOP /tmp/gw999.ipk 11)
	res=ok; [ "$r" != 0 ] || res="opkg rc=0"; grep -q 'not enough flash space' /res/11.out || res="$res, no message"
	[ "$(gst)" = "$GV99" ] || res="$res, state $(gst)"; [ "$(inr "sha256sum $SO" | cut -c1-16)" = "$s0" ] || res="$res, driver modified"
	ck "gsmgw upgrade, $l KB free: rejected, installed version intact" "$res"
	grep -h 'not enough flash space' /res/7.out /res/11.out | head -2
	# ---- uninstall (B8, RUT951 2026-11-27): up to r157, the runtime extracted in RAM (~4.4 MB) and the
	# generated configuration (SIP passwords) stayed until the next reboot, and the empty directories
	# stayed in flash (the RutOS busybox find has no -exec). A file added by the user is kept.
	# Fresh root: after the refused upgrade above, opkg leaves the package "Status: deinstall user
	# installed", and a remove from that state deletes neither files nor runs postrm (seen 2026-11-27).
	root 4000; OP /tmp/rt2.ipk 12 >/dev/null; cp "$GW" $R/tmp/gw.ipk; r=$(GOP /tmp/gw.ipk 13)
	[ "$r" = 0 ] && [ "$(gst)" = "$GV" ] || echo "   uninstall scenario: install failed (rc=$r, state $(gst))"
	inr "mkdir -p /tmp/gsmgw/root/usr /var/run/gsmgw/etc /etc/gsmgw && echo x > /var/run/gsmgw/etc/pjsip.conf && echo 1 > /etc/gsmgw/sms.seen && echo https://mirror.example > /etc/gsmgw/mirrors"
	chroot $R /usr/bin/env GSMGW_NO_RESTART=1 /bin/opkg -f /tmp/opkg-t.conf remove gsmgw > /res/14.out 2>&1; r=$?
	res=ok; [ "$r" = 0 ] || res="opkg rc=$r"; [ -z "$(gst)" ] || res="$res, state $(gst)"
	inr "test -e /tmp/gsmgw" && res="$res, runtime left in RAM"
	inr "test -e /var/run/gsmgw" && res="$res, generated files left in RAM"
	inr "test -e /etc/gsmgw/sms.seen" && res="$res, sms.seen left"
	inr "test -s /etc/gsmgw/mirrors" || res="$res, user file removed"
	# /usr/share/gsmgw itself stays: it also holds runtime.tar.gz, of the still installed gsmgw-runtime
	for d in /usr/share/gsmgw/flash.kb /usr/share/gsmgw/templates /usr/share/gsmgw/modules /usr/libexec/gsmgw /www/gsmgw /etc/config/gsmgw; do inr "test -e $d" && res="$res, $d left"; done
	inr "test -s $AR" || res="$res, runtime archive (other package) removed"
	ck "gsmgw uninstall: nothing left in RAM (runtime, generated files) nor in flash, user file and runtime package kept" "$res"
	grep -q uhttpd /res/14.out && echo "   (opkg remove output mentions uhttpd)"
	# ---- first install under /usr/local (like the firmware's opkg.conf) and web page. The page uses /ubus
	# where the router serves it (RutOS 7.14.5: rpcd permission file, taken into account without restarting
	# anything) and the REST API /api otherwise (RutOS 7.24). The 7.14.5 REST API is not used: it reads its
	# routes and module locations only when uhttpd starts, and /usr/lib is read-only on the router. Nothing
	# is copied outside /usr/local. On 7.14.5 a dangling link or an unreadable file in path.d breaks the
	# whole API (hence the WebUI): after install and removal, the API must still load.
	root 4000; printf 'dest l /usr/local\n' >> $R/tmp/opkg-t.conf; cp "$GW" $R/tmp/gw.ipk
	chroot $R /bin/opkg -f /tmp/opkg-t.conf -d l install /tmp/rt2.ipk > /res/15.out 2>&1
	L=/usr/share/vuci/path.d/gsmgw.json; LM=/usr/lib/lua/api/services/gsmgw.lua
	APIOK='local ok, r = pcall(require, "api.paths_register") if not ok then print("API does not load: " .. tostring(r)) os.exit() end
		for _, u in ipairs({ "/gsmgw/actions/call", "/login" }) do print(u .. "=" .. (r.parse_url(u) and "yes" or "no")) end'
	chroot $R /usr/bin/env GSMGW_NO_RESTART=1 /bin/opkg -f /tmp/opkg-t.conf -d l install /tmp/gw.ipk > /res/16.out 2>&1; r=$?
	res=ok; [ "$r" = 0 ] || res="opkg rc=$r"; inr "test -s /usr/local/usr/sbin/gsmgw-ubusd" || res="$res, not installed under /usr/local"
	inr "test -e $L || test -e $LM" && res="$res, copy made outside /usr/local"
	grep -q '"gsmgw": \[ "status"' $R/usr/local/usr/share/rpcd/acl.d/gsmgw.json 2>/dev/null || res="$res, no /ubus permission (rpcd acl.d) for the page under /usr/local"
	inr "grep -q '^new ' /etc/gsmgw/origin" || res="$res, first install not recorded as new (origin: $(inr 'cat /etc/gsmgw/origin' 2>&1))"
	if inr "test -f /usr/lib/lua/api/paths_register.lua"; then
		chroot $R /usr/bin/lua -e "$APIOK" > /res/route.out 2>&1
		grep -q '^/login=yes' /res/route.out || res="$res, API after install: $(tr '\n' ' ' < /res/route.out)"
		what="RutOS 7.14.5 (page through /ubus): nothing outside /usr/local, permission present, API still loads"
	else
		what="firmware reading the routes and modules under /usr/local: nothing outside /usr/local, permission present"
	fi
	ck "first install under /usr/local: $what" "$res"
	chroot $R /usr/bin/env GSMGW_NO_RESTART=1 /bin/opkg -f /tmp/opkg-t.conf remove gsmgw > /res/17.out 2>&1; r=$?
	res=ok; [ "$r" = 0 ] || res="opkg rc=$r"; inr "test -e /etc/gsmgw/origin" && res="$res, origin left"
	if inr "test -f /usr/lib/lua/api/paths_register.lua"; then
		chroot $R /usr/bin/lua -e "$APIOK" > /res/route2.out 2>&1
		grep -q '^/login=yes' /res/route2.out && grep -q '^/gsmgw/actions/call=no' /res/route2.out || res="$res, API after removal: $(tr '\n' ' ' < /res/route2.out)"
	fi
	ck "uninstall under /usr/local: WebUI API still loads, nothing left" "$res"

	# ---- MIGRATION from rut360gw (former name), with the packages of the versions deployed on the routers
	# rebuilt from the git history (tests/legacy-ipk.sh, LEGACY of target.conf). Plan § 5.4, two steps
	# through the WebUI: install gsmgw (gsmgw-runtime replaces rut360gw-runtime; gsmgw takes over the
	# configuration and the state, stops and disables rut360gw), then uninstall rut360gw, whose postrm must
	# then restore NOTHING (RutOS stays aligned) nor touch gsmgw. Finally the removal of gsmgw restores the
	# original RutOS values.
	CU=call_utils.call.action
	pk() { inr "opkg -f /tmp/opkg-t.conf status $1" 2>/dev/null | awk '/^Status:.* installed/ && !/not-installed/ {print "yes"}'; }
	for old in /ipk/legacy/rut360gw_*_${PKG_ARCH}.ipk; do
		[ -f "$old" ] || continue
		ov=$(tar -xzOf "$old" ./control.tar.gz | tar -xzO ./control | sed -n 's/^Version: //p')
		root 8000; printf 'dest l /usr/local\n' >> $R/tmp/opkg-t.conf
		cp "$old" /ipk/legacy/rut360gw-runtime_*_${PKG_ARCH}.ipk $R/tmp/; cp "$GW" $R/tmp/gw.ipk
		chroot $R /usr/bin/env RUT360GW_NO_RESTART=1 /bin/opkg -f /tmp/opkg-t.conf -d l install /tmp/rut360gw-runtime_18.15.1-4_${PKG_ARCH}.ipk "/tmp/${old##*/}" > /res/m1.out 2>&1
		# state of a working rut360gw: enabled, settings, RutOS aligned (call_utils action removed, its
		# original value saved), relayed SMS, firewall rules, files of the user and of an old version
		cat > $R/tmp/state.sh <<EOS
touch /etc/config/call_utils
uci -q get call_utils.call >/dev/null || { uci set call_utils.call=call; uci commit call_utils; }
uci -q delete $CU; uci commit call_utils
uci set rut360gw.main.enabled=1; uci set rut360gw.server.host=sip.example.test; uci set rut360gw.local.password=lp-secret-1; uci commit rut360gw
mkdir -p /etc/rut360gw/wg; echo $CU=reject > /etc/rut360gw/rutos.orig; echo 1234 > /etc/rut360gw/sms.seen
echo k > /etc/rut360gw/wg/privatekey; echo https://m.example.test > /etc/rut360gw/mirrors
for r in rut360gw_antispoof rut360gw_sip_lan rut360gw_sip_lan_drop; do uci set firewall.\$r=rule; uci set firewall.\$r.name=\$r; done
uci commit firewall
EOS
		inr "sh /tmp/state.sh"
		# step 1: install gsmgw (runtime first, then the gateway, like the WebUI archive)
		chroot $R /usr/bin/env GSMGW_NO_RESTART=1 /bin/opkg -f /tmp/opkg-t.conf -d l install /tmp/rt2.ipk > /res/m2.out 2>&1; r1=$?
		chroot $R /usr/bin/env GSMGW_NO_RESTART=1 /bin/opkg -f /tmp/opkg-t.conf -d l install /tmp/gw.ipk > /res/m3.out 2>&1; r2=$?
		res=ok; [ "$r1$r2" = 00 ] || res="opkg rc=$r1/$r2"
		[ "$(pk rut360gw-runtime)" = yes ] && res="$res, rut360gw-runtime still installed"
		[ "$(pk gsmgw-runtime)$(pk gsmgw)$(pk rut360gw)" = yesyesyes ] || res="$res, packages: gsmgw-runtime=$(pk gsmgw-runtime) gsmgw=$(pk gsmgw) rut360gw=$(pk rut360gw)"
		[ "$(inr 'uci -q get gsmgw.server.host')" = sip.example.test ] && [ "$(inr 'uci -q get gsmgw.local.password')" = lp-secret-1 ] && [ "$(inr 'uci -q get gsmgw.main.enabled')" = 1 ] || res="$res, configuration not taken over"
		inr "grep -q '^config gsmgw .main.' /etc/config/gsmgw" || res="$res, type of the main section"
		[ "$(inr 'ls -l /etc/config/gsmgw' | cut -c1-10)" = "-rw-------" ] || res="$res, mode of /etc/config/gsmgw"
		inr "grep -q -x '$CU=reject' /etc/gsmgw/rutos.orig && ! test -e /etc/rut360gw/rutos.orig" || res="$res, rutos.orig not moved"
		inr "grep -q 1234 /etc/gsmgw/sms.seen && test -s /etc/gsmgw/mirrors && test -s /etc/rut360gw/wg/privatekey" || res="$res, state files"
		[ "$(inr 'uci -q get rut360gw.main.enabled')" = 0 ] || res="$res, rut360gw still enabled"
		inr "ls /etc/rc.d/ | grep -q -E '^S[0-9]+rut360gw$'" && res="$res, rut360gw service still enabled at boot"
		inr "uci show firewall | grep -q rut360gw_" && res="$res, rut360gw firewall rules left"
		inr "uci -q get $CU" >/dev/null && res="$res, RutOS setting restored ($CU=$(inr "uci -q get $CU"))"
		inr "grep -q '^rut360gw $ov ' /etc/gsmgw/origin" || res="$res, origin: $(inr 'cat /etc/gsmgw/origin' 2>&1)"
		ck "migration from rut360gw $ov, step 1 (install gsmgw): runtime replaced, configuration and state taken over, rut360gw stopped, RutOS untouched" "$res"
		# step 2: uninstall rut360gw
		chroot $R /bin/opkg -f /tmp/opkg-t.conf remove rut360gw > /res/m4.out 2>&1; r=$?
		res=ok; [ "$r" = 0 ] || res="opkg rc=$r"; [ -z "$(pk rut360gw)" ] || res="$res, rut360gw still installed"
		inr "uci -q get $CU" >/dev/null && res="$res, RutOS setting restored by the old postrm"
		[ "$(pk gsmgw)$(pk gsmgw-runtime)" = yesyes ] || res="$res, gsmgw removed"
		inr "test -s /etc/gsmgw/rutos.orig && test -s /etc/config/gsmgw && test -s /usr/local/usr/share/gsmgw/runtime.tar.gz" || res="$res, gsmgw state or runtime damaged"
		inr "test -s /etc/rut360gw/wg/privatekey" || res="$res, user files of /etc/rut360gw removed"
		ck "migration from rut360gw $ov, step 2 (uninstall rut360gw): nothing restored, gsmgw intact, user files kept" "$res"
		# end: uninstalling gsmgw restores the original RutOS values
		chroot $R /usr/bin/env GSMGW_NO_RESTART=1 /bin/opkg -f /tmp/opkg-t.conf remove gsmgw > /res/m5.out 2>&1; r=$?
		res=ok; [ "$r" = 0 ] || res="opkg rc=$r"
		[ "$(inr "uci -q get $CU")" = reject ] || res="$res, $CU not restored"
		inr "test -e /etc/gsmgw/rutos.orig || test -e /etc/gsmgw/origin" && res="$res, state left"
		ck "after migration from rut360gw $ov: uninstall gsmgw restores the original RutOS values" "$res"
	done
	# ---- MIGRATION with the flash space of a RUT951 (2026-12-01: about 380 KB free with rut360gw r162
	# and its runtime, while gsmgw needs ~260 KB + 128 KB of margin). gsmgw-runtime replaces the old runtime
	# (same size: nothing gained), then gsmgw must still fit: during the takeover its margin is 64 KB,
	# the space of rut360gw coming back at step 2. The preinst of gsmgw is run alone with GNEW+100 KB free:
	# tmpfs does not compress (jffs2 does), so a real install would need the raw size of the files.
	old=$(ls /ipk/legacy/rut360gw_*_${PKG_ARCH}.ipk 2>/dev/null | tail -1)
	if [ -n "$old" ]; then
		root 8000; printf 'dest l /usr/local\n' >> $R/tmp/opkg-t.conf
		cp "$old" /ipk/legacy/rut360gw-runtime_*_${PKG_ARCH}.ipk $R/tmp/
		chroot $R /usr/bin/env RUT360GW_NO_RESTART=1 /bin/opkg -f /tmp/opkg-t.conf -d l install /tmp/rut360gw-runtime_18.15.1-4_${PKG_ARCH}.ipk "/tmp/${old##*/}" > /res/t1.out 2>&1
		chroot $R /usr/bin/env GSMGW_NO_RESTART=1 /bin/opkg -f /tmp/opkg-t.conf -d l install /tmp/rt2.ipk > /res/t2.out 2>&1; r1=$?
		tar -xzOf "$GW" ./control.tar.gz | tar -xzO ./preinst > $R/tmp/gw-preinst
		leave $(( GNEW + 100 )); l=$(libre)
		chroot $R /usr/bin/env PKG_ROOT=/usr/local /bin/sh /tmp/gw-preinst > /res/t3.out 2>&1; r2=$?
		# counter-test: same free space, without rut360gw (first install): the normal 128 KB margin refuses
		inr "mv /usr/local/usr/share/rut360gw/templates /usr/local/usr/share/rut360gw/t.away"
		chroot $R /usr/bin/env PKG_ROOT=/usr/local /bin/sh /tmp/gw-preinst > /res/t4.out 2>&1; r3=$?
		res=ok; [ "$r1" = 0 ] || res="runtime replacement rc=$r1"
		[ "$r2" = 0 ] || res="$res, refused during the takeover ($(head -1 /res/t3.out))"
		[ "$r3" != 0 ] && grep -q 'reserve 128 KB' /res/t4.out || res="$res, counter-test: accepted without rut360gw"
		ck "migration with the flash space of a RUT951 ($l KB free for gsmgw ~$GNEW KB): accepted during the takeover (64 KB margin), refused otherwise (128 KB)" "$res"
	fi
fi
echo "Result: $P PASS / $F FAIL"
umount $R/proc; umount $R
