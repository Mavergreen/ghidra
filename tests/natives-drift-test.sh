#!/bin/sh
# platform: host-agnostic
#   usage: GHIDRA_SRC=<upstream source tree> sh tests/natives-drift-test.sh
#          build/natives.list against what upstream's Gradle files say for the five programs.
set -eu
REPO="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "natives-drift-test: FAIL: $*" >&2; exit 1; }
[ -n "${GHIDRA_SRC:-}" ] || { echo "natives-drift-test: SKIP: GHIDRA_SRC is unset"; exit 77; }
T="$(mktemp -d "${TMPDIR:-/tmp}/natives-drift.XXXXXX")"
trap 'rm -rf "$T"' EXIT

DECOMPILER=Ghidra/Features/Decompiler/buildNatives.gradle
GRADLE="$DECOMPILER Ghidra/Features/FileFormats/buildNatives.gradle GPL/DemanglerGnu/build.gradle"
FIVE='^(decompile|sleigh|demangler_gnu_v2_24|demangler_gnu_v2_41|lzfse)$'

compare() {  # compare <source root>
  : > "$T/upstream"
  for g in $GRADLE; do
    awk -f "$REPO/build/gradle-natives.awk" "$1/$g" >> "$T/upstream" || return 2
  done
  awk -v five="$FIVE" '$1 ~ five' "$REPO/build/natives.list" > "$T/ours" || return 2
  LC_ALL=C sort "$T/ours" > "$T/ours.sorted" || return 2
  LC_ALL=C sort "$T/upstream" > "$T/upstream.sorted" || return 2
  # platform: diff exits 1 on a difference and 2 when it could not compare (10.9 and GNU); only 1 is drift
  d=0; diff "$T/ours.sorted" "$T/upstream.sorted" || d=$?
  case $d in 0) return 0 ;; 1) ;; *) return 2 ;; esac
  echo "upstream's native recipe changed: update build/natives.list"
  return 1
}

rc=0; compare "$GHIDRA_SRC" || rc=$?
case $rc in
  0) ;;
  1) fail "build/natives.list differs from $GHIDRA_SRC (< list, > Gradle)" ;;
  *) fail "could not read the Gradle files under $GHIDRA_SRC or build/natives.list" ;;
esac

# What compare could not read is not reported as drift
rc=0; compare "$T/absent" > "$T/report" 2>&1 || rc=$?
[ "$rc" = 2 ] || fail "missing Gradle files: compare exited $rc, not 2"
rc=0; ( diff() { return 2; }; compare "$GHIDRA_SRC" ) > "$T/report" 2>&1 || rc=$?
[ "$rc" = 2 ] || fail "a diff that could not run: compare exited $rc, not 2"

for g in $GRADLE; do
  mkdir -p "$T/root/${g%/*}"
  cp "$GHIDRA_SRC/$g" "$T/root/$g"
done
sed '/include "xml\.cc"/d' "$GHIDRA_SRC/$DECOMPILER" > "$T/root/$DECOMPILER"
rc=0; compare "$T/root" > "$T/report" || rc=$?
[ "$rc" = 1 ] || fail "a Gradle file without xml.cc: compare exited $rc, not 1"
grep -q '^< decompile cpp .* xml\.cc$' "$T/report" || fail "the dropped xml.cc is not reported: $(cat "$T/report")"
grep -qF "upstream's native recipe changed: update build/natives.list" "$T/report" \
  || fail "no advice in the report: $(cat "$T/report")"

# spec: task-3-review.md "Important": every recipe change reaches the diff, parsed or not
drifts() {  # drifts <text of a decompiler Gradle line> <lines to add after it> <regexp the report must hold>
  awk -v after="$1" -v add="$2" '{ print } !done && index($0, after) { print add; done = 1 }' \
    "$GHIDRA_SRC/$DECOMPILER" > "$T/root/$DECOMPILER"
  rc=0; compare "$T/root" > "$T/report" || rc=$?
  [ "$rc" = 1 ] || fail "adding '$2': compare exited $rc, not 1"
  grep -q -- "$3" "$T/report" || fail "adding '$2' is not named: $(cat "$T/report")"
}
SRCLINE='include "marshal.cc"'
CLANG='b.cppCompiler.args "-w"'
drifts "$SRCLINE" 'include fileTree("more")' '^> ? .* include fileTree("more")$'
drifts "$SRCLINE" 'include("new.cc")' '^> decompile cpp .* new\.cc$'
drifts "$SRCLINE" "include 'quoted.cc'" '^> decompile cpp .* quoted\.cc$'
drifts "$SRCLINE" 'builtBy yacc' '^> ? .* builtBy yacc$'
drifts "$CLANG" 'b.cppCompiler.define("NEWDEF")' '^> decompile flags cpp .* -DNEWDEF$'
drifts "$CLANG" 'if (b.targetPlatform.operatingSystem.macOsX) {\n b.cppCompiler.args "-DMACNEW"\n }' \
  '^> ? .* b\.cppCompiler\.args "-DMACNEW"$'
drifts "$CLANG" 'if (b.targetPlatform.operatingSystem.macOsX) { b.cppCompiler.args "-DONELINE" }' \
  '^> ? .* b\.cppCompiler\.args "-DONELINE"$'
drifts "$CLANG" 'b.linker.args "-lz"' '^> ? .* b\.linker\.args "-lz"$'
drifts "$CLANG" 'b.cppCompiler.args "-DA", extra' '^> ? .* b\.cppCompiler\.args "-DA", extra$'

# A statement before "source {" leaves the block recognised: it is the only line that differs
drifts 'cpp {' 'builtBy yaccFirst' '^> ? .* builtBy yaccFirst$'
if grep -q '^<' "$T/report"; then fail "a statement before source { lost records: $(cat "$T/report")"; fi
# A dotted path adds sources with no sources{} block
SPEC='decompile(NativeExecutableSpec) {'
drifts "$SPEC" 'sources.cpp.source.include "dotted.cc"' '^> ? .* sources\.cpp\.source\.include "dotted\.cc"$'
drifts "$SPEC" 'sources.cpp.source {\n include "dotted.cc"\n }' '^> ? .* sources\.cpp\.source$'
drifts "$SRCLINE" 'exclude "xml.cc"' '^> decompile cpp .* !xml\.cc$'

changes() {  # changes <Gradle file> <sed script> <regexp the report must hold>
  for g in $GRADLE; do cp "$GHIDRA_SRC/$g" "$T/root/$g"; done
  sed "$2" "$GHIDRA_SRC/$1" > "$T/root/$1"
  rc=0; compare "$T/root" > "$T/report" || rc=$?
  [ "$rc" = 1 ] || fail "$1 after [$2]: compare exited $rc, not 1"
  grep -q -- "$3" "$T/report" || fail "$1 after [$2] is not named: $(cat "$T/report")"
}
changes "$DECOMPILER" '/b\.cppCompiler\.args "-w"/d' '^< decompile flags cpp .* -w$'
changes "$DECOMPILER" 's/"LOCAL_ZLIB"/"OTHER_ZLIB"/' '^> sleigh flags cpp .* -DOTHER_ZLIB$'
changes GPL/DemanglerGnu/build.gradle 's/"-DMAIN_CPLUS_DEM"/"-DOTHER"/' \
  '^> demangler_gnu_v2_24 flags c -DOTHER '

echo "natives-drift-test: PASS"
