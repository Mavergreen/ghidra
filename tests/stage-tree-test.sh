#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/stage-tree-test.sh
#          build/stage-tree.sh against a fixture release zip and stand-in natives: other platforms' os/
#          directories go, the five natives land, and a bad zip, missing native or existing DEST is refused.
set -eu
REPO="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "stage-tree-test: FAIL: $*" >&2; exit 1; }
command -v zip >/dev/null 2>&1 || { echo "stage-tree-test: SKIP: no zip to build the fixture with" >&2; exit 77; }
T="$(mktemp -d "${TMPDIR:-/tmp}/stage tree.XXXXXX")"
trap 'rm -rf "$T"' EXIT
T="$(cd "$T" && pwd)"

file() { mkdir -p "$(dirname "$1")"; echo "${2:-$1}" > "$1"; }
P="$T/z/ghidra_9.9_PUBLIC"
for f in ghidraRun support/analyzeHeadless \
  Ghidra/Features/Decompiler/os/mac_arm_64/z Extensions/Ghidra/Skeleton/os/mac_arm_64/z \
  Ghidra/Features/Decompiler/os/linux_x86_64/x Ghidra/Features/Decompiler/os/win_x86_64/y \
  Extensions/Ghidra/Skeleton/os/linux_x86_64/x Extensions/Ghidra/Skeleton/os/win_x86_64/y \
  Extensions/Ghidra/Skeleton/os/mac_x86_64/README.txt \
  GPL/DMG/data/os/win_x86_32/y "GPL/DMG/data/os/win_x86_64/a b" \
  Ghidra/Features/GhidraServer/os/readme.txt
do file "$P/$f"; done
( cd "$T/z" && zip -qr "$T/good.zip" ghidra_9.9_PUBLIC ) || exit 1
NATIVES="decompile sleigh demangler_gnu_v2_24 demangler_gnu_v2_41 lzfse"
for n in $NATIVES; do file "$T/natives/$n" "native $n"; chmod 644 "$T/natives/$n"; done

run() {  # run <zip> <natives> <dest>
  rc=0
  sh "$REPO/build/stage-tree.sh" "$1" "$2" "$3" > "$T/o" 2> "$T/e" || rc=$?
}

D="$T/out dir/Ghidra Tree"
# spec: build/stage-tree.sh -- the pkg installs as root, so a closed directory stays closed to users
umask 077
run "$T/good.zip" "$T/natives" "$D"
umask 022
[ "$rc" = 0 ] || fail "good zip: exit $rc: $(cat "$T/e")"
closed="$(find "$T/out dir" -type d ! -perm -755)"
[ -z "$closed" ] || fail "under umask 077, directories not world-traversable: $closed"
for f in ghidraRun support/analyzeHeadless Extensions/Ghidra/Skeleton/os/mac_x86_64/README.txt \
  Ghidra/Features/GhidraServer/os/readme.txt
do [ -f "$D/$f" ] || fail "$f is missing"; done
left="$(find "$D" -name 'linux_*' -o -name 'win_*' -o -name 'mac_arm*')"
[ -z "$left" ] || fail "other platforms remain: $left"
for p in Ghidra/Features/Decompiler/os/mac_x86_64/decompile Ghidra/Features/Decompiler/os/mac_x86_64/sleigh \
  GPL/DemanglerGnu/os/mac_x86_64/demangler_gnu_v2_24 GPL/DemanglerGnu/os/mac_x86_64/demangler_gnu_v2_41 \
  Ghidra/Features/FileFormats/os/mac_x86_64/lzfse
do
  [ -f "$D/$p" ] || fail "$p is missing"
  [ "$(cat "$D/$p")" = "native ${p##*/}" ] || fail "$p is not the native"
  case "$(ls -l "$D/$p")" in -rwxr-xr-x*) ;; *) fail "$p is not mode 0755" ;; esac
done
if grep -r /usr/local/mavergreen "$D" >/dev/null; then fail "a file names /usr/local/mavergreen"; fi
[ -z "$(find "$D" -name '._*' -o -path '*/usr/local/mavergreen*')" ] || fail "._ files or an install path in DEST"
[ "$(ls -A "$T/out dir")" = "Ghidra Tree" ] || fail "scratch left beside DEST: $(ls -A "$T/out dir")"

refused() {  # refused <what> <zip> <natives> <text stderr must hold>
  run "$2" "$3" "$T/refused/tree"
  [ "$rc" != 0 ] || fail "$1 was not refused"
  grep -qF -- "$4" "$T/e" || fail "$1: stderr does not name '$4': $(cat "$T/e")"
  [ ! -e "$T/refused/tree" ] || fail "$1: refused, yet DEST exists"
  [ -z "$(ls -A "$T/refused" 2>/dev/null)" ] || fail "$1: scratch left behind"
}

run "$T/good.zip" "$T/natives" "$D"
[ "$rc" != 0 ] || fail "an existing DEST was not refused"
grep -qF "already exists" "$T/e" || fail "existing DEST: $(cat "$T/e")"
[ -f "$D/ghidraRun" ] || fail "an existing DEST was damaged"

for n in $NATIVES; do
  rm -rf "$T/short"; cp -R "$T/natives" "$T/short"; rm "$T/short/$n"
  refused "a missing $n" "$T/good.zip" "$T/short" "$n"
done

file "$T/none/other/x"; ( cd "$T/none" && zip -qr "$T/none.zip" other ) || exit 1
refused "a zip without ghidra_*_PUBLIC" "$T/none.zip" "$T/natives" "exactly one"
file "$T/two/ghidra_1_PUBLIC/x"; file "$T/two/ghidra_2_PUBLIC/x"
( cd "$T/two" && zip -qr "$T/two.zip" ghidra_1_PUBLIC ghidra_2_PUBLIC ) || exit 1
refused "a zip with two ghidra_*_PUBLIC" "$T/two.zip" "$T/natives" "exactly one"

echo "stage-tree-test: PASS"
