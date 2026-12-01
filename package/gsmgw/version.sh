#!/bin/sh
# version.sh — version of the gsmgw package, printed on stdout.
#
#   sh version.sh            the work tree: .dirty is added when tracked files are modified
#   sh version.sh <commit>   that commit (used by the export of the public repository)
#
#   X.Y.Z-0                  commit carrying the release tag vX.Y.Z (annotated): the published version,
#                            identical in the development repository and in the public repository
#   X.Y.Z-N.g<hash>          N commits after the last release tag vX.Y.Z (git describe): development build
#   X.Y.Z-N.g<hash>.dirty    work tree with uncommitted changes: never taken for the build of that commit
#
# Candidate tags (vX.Y.Z-rcN) are not release tags. Without git, or without any release tag (source
# archive of the public repository), the VERSION file at the top of the tree gives the version.
# opkg orders these versions as wanted (checked with the opkg of each firmware, tests/opkg-runtime-test.sh):
#   X.Y.Z-0 < X.Y.Z-1.g<a> < X.Y.Z-1.g<a>.dirty < X.Y.Z-2.g<b> < (next release) X'.Y'.Z'-0
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
REV=${1:-}
# "cd" rather than "git -C": under Git Bash with MSYS_NO_PATHCONV=1 (CI), git.exe does not understand /d/...
d=$(cd "$HERE" && git describe --tags --long --abbrev=7 --match 'v[0-9]*.[0-9]*.[0-9]*' --exclude 'v*-*' "${REV:-HEAD}" 2>/dev/null) || d=
if [ -z "$d" ]; then
	f=$HERE/../../VERSION
	if [ -s "$f" ]; then v=$(head -n 1 "$f"); else v=; fi
	case "$v" in
		[0-9]*.[0-9]*.[0-9]*-[0-9]*) echo "$v"; exit 0 ;;
		*) echo "version.sh: no release tag vX.Y.Z reachable from ${REV:-HEAD} and no valid VERSION file" >&2; exit 1 ;;
	esac
fi
# d = vX.Y.Z-N-g<hash>
hash=${d##*-g}; rest=${d%-g*}; n=${rest##*-}; tag=${rest%-*}; x=${tag#v}
case "$x.$n" in *[!0-9.]*) echo "version.sh: unexpected git describe output: $d" >&2; exit 1 ;; esac
dirty=
[ -z "$REV" ] && [ -n "$(cd "$HERE" && git status --porcelain --untracked-files=no 2>/dev/null)" ] && dirty=.dirty
if [ "$n" = 0 ] && [ -z "$dirty" ]; then echo "$x-0"; else echo "$x-$n.g$hash$dirty"; fi
