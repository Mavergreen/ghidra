#!/bin/sh
# platform: macOS-only -- it runs the installed product on Mac OS X 10.9
#   usage: sh tests/smoke-mavericks.sh VERSION
#          The installed Ghidra VERSION runs its five natives and decompiles /bin/ls's entry point with
#          no JAVA_HOME, on jdk25. GHIDRA_APP and GHIDRA_BIN point it at another copy (an extracted
#          archive), which has no installed manifest to check. Exit 77 off Darwin 13 or without VERSION.
set -eu
unset CDPATH
REPO="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "smoke-mavericks: FAIL: $*" >&2; exit 1; }
skip() { echo "smoke-mavericks: SKIP: $*" >&2; exit 77; }
case "$(uname -s)-$(uname -r)" in Darwin-13.*) ;; *) skip "not Mac OS X 10.9" ;; esac
[ $# -gt 0 ] || skip "no VERSION (usage: sh tests/smoke-mavericks.sh VERSION)"
[ $# -eq 1 ] || { echo "usage: sh tests/smoke-mavericks.sh VERSION" >&2; exit 2; }
V=$1

APP="${GHIDRA_APP:-/Applications/Mavericks Ghidra.app}"
BIN="${GHIDRA_BIN:-/usr/local/mavergreen/bin}"
JDK=/usr/local/mavergreen/jdk25
T="$(mktemp -d "${TMPDIR:-/tmp}/ghidra smoke.XXXXXX")"
trap 'rm -rf "$T"' EXIT
trap 'exit 1' HUP INT TERM

if [ -n "${GHIDRA_APP:-}${GHIDRA_BIN:-}" ]; then
  echo "smoke-mavericks: GHIDRA_APP or GHIDRA_BIN is set: NOT checking the installed manifest's version" >&2
else
  manifest=/usr/local/mavergreen/ghidra/mavergreen.plist
  [ -f "$manifest" ] || fail "no $manifest: is the pkg installed?"
  got="$(/usr/libexec/PlistBuddy -c 'Print :version' "$manifest")" || fail "cannot read the version in $manifest"
  [ "$got" = "$V" ] || fail "$manifest says version $got, not $V"
fi

tree="$APP/Contents/Resources/ghidra"
[ -d "$tree" ] || fail "no $tree"
decompiler="$tree/Ghidra/Features/Decompiler/os/mac_x86_64"
demangler="$tree/GPL/DemanglerGnu/os/mac_x86_64"
lzfse="$tree/Ghidra/Features/FileFormats/os/mac_x86_64/lzfse"

# spec: Ghidra/Features/Decompiler's decompiler process, driven by DecompileEntry.java below, is how
#       decompile runs; the other four run by hand as tests/natives-test.sh runs them.
for p in demangler_gnu_v2_41 demangler_gnu_v2_24; do
  got="$(echo _ZN3foo3barEv | "$demangler/$p")" || fail "$p exited non-zero"
  [ "$got" = 'foo::bar()' ] || fail "$p printed '$got', not 'foo::bar()'"
done
printf hello | "$lzfse" -encode > "$T/hello.lzfse" || fail "lzfse -encode failed"
got="$("$lzfse" -decode < "$T/hello.lzfse")" || fail "lzfse -decode failed"
[ "$got" = hello ] || fail "lzfse round trip printed '$got', not 'hello'"
# platform: the release ships no Toy processor, whose spec natives-test.sh compiles from the source tree
spec="$tree/Ghidra/Processors/8051/data/languages/8051.slaspec"
"$decompiler/sleigh" "$spec" "$T/8051.sla" > "$T/sleigh.log" 2>&1 || fail "sleigh failed on $spec: $(cat "$T/sleigh.log")"
[ -s "$T/8051.sla" ] || fail "sleigh wrote no 8051.sla"
echo "smoke-mavericks: demanglers, lzfse and sleigh run"

"$JDK/bin/java" -version > "$T/jdk" 2>&1 || fail "$JDK/bin/java -version failed"
build="$(sed -n 's/.*Runtime Environment (build \([^)]*\)).*/\1/p' "$T/jdk")"
[ -n "$build" ] || fail "no build string in $JDK/bin/java -version: $(cat "$T/jdk")"

mkdir "$T/proj"
rc=0
# platform: 10.9's /usr/bin/env has no -u
( unset JAVA_HOME; PATH=/usr/bin:/bin; export PATH
  exec "$BIN/analyzeHeadless" "$T/proj" p -import /bin/ls \
    -scriptPath "$REPO/tests/ghidra_scripts" -postScript DecompileEntry.java ) > "$T/headless.log" 2>&1 || rc=$?
grep 'DECOMPILED-' "$T/headless.log" || true
[ "$rc" = 0 ] || { tail -40 "$T/headless.log" >&2; fail "analyzeHeadless exited $rc"; }
# platform: analyzeHeadless exits 0 when a post-script throws, so only the script's own line is proof
# spec: tests/ghidra_scripts/DecompileEntry.java -- it names the function it decompiled, entry when it is the
#       program's own entry point
grep -q 'DECOMPILED-OK [1-9][0-9]* entry at ' "$T/headless.log" \
  || { tail -40 "$T/headless.log" >&2; fail "no DECOMPILED-OK for the entry point of /bin/ls"; }
grep -F "(build $build" "$T/headless.log" || { head -20 "$T/headless.log" >&2; fail "Ghidra did not run on $JDK ($build)"; }
echo "smoke-mavericks: PASS ($V)"
