#!/bin/sh
# version-test.sh — unit test of package/gsmgw/version.sh (version of the package, plan § 5.5), on a
# throw-away git repository: release tag, development builds, .dirty, candidate tag, VERSION file.
# The order of these versions for opkg is checked with the opkg of each firmware (opkg-runtime-test.sh).
# Usage: sh tests/version-test.sh     (needs git; run by the CI "unit" stage)
set -u
# "cd" rather than "git -C": under Git Bash with MSYS_NO_PATHCONV=1 (CI), git.exe does not understand /tmp/...
SRC=$(cd "$(dirname "$0")/../package/gsmgw" && pwd)/version.sh
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
P=0; F=0
ck() { if [ "$2" = "$3" ]; then echo "PASS  $1: $2"; P=$((P + 1)); else echo "FAIL  $1: got '$2', expected '$3'"; F=$((F + 1)); fi; }
v() { sh "$T/r/package/gsmgw/version.sh" "$@" 2>/dev/null || echo "<error>"; }
g() { (cd "$T/r" && git -c core.autocrlf=false -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false -c tag.gpgsign=false "$@" >/dev/null); }
mkdir -p "$T/r/package/gsmgw" && cp "$SRC" "$T/r/package/gsmgw/" && echo a > "$T/r/f"
(cd "$T/r" && git init -q) && g add -A && g commit -q -m one
ck "no release tag, no VERSION file" "$(v)" "<error>"
g tag -a v0.1.0-rc1 -m rc1
ck "candidate tag only (not a release)" "$(v)" "<error>"
g tag -a v0.3.0 -m release
ck "commit carrying the release tag" "$(v)" "0.3.0-0"
echo b > "$T/r/f"
h=$(cd "$T/r" && git rev-parse --short=7 HEAD)
ck "release commit with uncommitted changes" "$(v)" "0.3.0-0.g$h.dirty"
g commit -q -a -m two; h2=$(cd "$T/r" && git rev-parse --short=7 HEAD)
ck "one commit after the release" "$(v)" "0.3.0-1.g$h2"
g tag -a v0.3.1-rc1 -m rc
ck "candidate tag after the release is ignored" "$(v)" "0.3.0-1.g$h2"
ck "given commit (export): release tag" "$(v v0.3.0)" "0.3.0-0"
echo c > "$T/r/f"
ck "given commit: work tree changes not counted" "$(v HEAD)" "0.3.0-1.g$h2"
# public source archive: no git, VERSION file written by the export
mkdir -p "$T/x/package/gsmgw" && cp "$SRC" "$T/x/package/gsmgw/"
ck "no git, no VERSION file" "$(sh "$T/x/package/gsmgw/version.sh" 2>/dev/null || echo "<error>")" "<error>"
echo 0.3.0-0 > "$T/x/VERSION"
ck "no git: VERSION file" "$(sh "$T/x/package/gsmgw/version.sh" 2>/dev/null || echo "<error>")" "0.3.0-0"
echo 'x;reboot' > "$T/x/VERSION"
ck "no git: invalid VERSION file refused" "$(sh "$T/x/package/gsmgw/version.sh" 2>/dev/null || echo "<error>")" "<error>"
echo "Result: $P PASS / $F FAIL"
[ "$F" = 0 ] && echo "Result: OK"
