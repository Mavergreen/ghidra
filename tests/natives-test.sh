#!/bin/sh
# platform: host-agnostic
#   usage: GHIDRA_NATIVES=<build-natives.sh's OUTDIR> [GHIDRA_SRC=<upstream source tree>] sh tests/natives-test.sh
#          The five native programs are x86_64 Mach-O for 10.9 that load only /usr/lib; on an Intel
#          Mac they are also run (GHIDRA_SRC is required there, for a SLEIGH spec to compile).
set -eu
REPO="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "natives-test: FAIL: $*" >&2; exit 1; }
[ -n "${GHIDRA_NATIVES:-}" ] || { echo "natives-test: SKIP: GHIDRA_NATIVES is unset"; exit 77; }
T="$(mktemp -d "${TMPDIR:-/tmp}/natives-test.XXXXXX")"
trap 'rm -rf "$T"' EXIT
. "$REPO/build/msc.sh"
env_lines="$(sh "$SHIPYARD/cc-env.sh" --sh --arch x86_64 "$REPO/components/clang22")" || fail "cc-env.sh failed"
eval "$env_lines"

PROGRAMS='decompile sleigh demangler_gnu_v2_24 demangler_gnu_v2_41 lzfse'
for p in $PROGRAMS; do
  b="$GHIDRA_NATIVES/$p"
  [ -x "$b" ] || fail "no executable $b"
  archs="$("$LIPO" -archs "$b")" || fail "$LIPO could not read $p"
  # platform: llvm-lipo -archs ends its line with a space
  archs="$(echo $archs)"
  [ "$archs" = x86_64 ] || fail "$p has arches '$archs', not x86_64"
  got="$(sh "$SHIPYARD/macho-slices.sh" "$b")" || fail "could not read $p's version load command"
  [ "$got" = "x86_64 EXECUTE 10.9 10.9" ] || fail "$p records '$got' (arch type minos sdk), not minos 10.9 sdk 10.9"
  "$OTOOL" -L "$b" > "$T/loads" || fail "$OTOOL -L could not read $p"
  sed 1d "$T/loads" | awk '{ print $1 }' > "$T/libs"
  [ -s "$T/libs" ] || fail "$p: no loaded libraries listed"
  if grep -v '^/usr/lib/' "$T/libs" > "$T/bad"; then fail "$p loads from outside /usr/lib: $(cat "$T/bad")"; fi
  echo "natives-test: $p: $got, loads $(tr '\n' ' ' < "$T/libs")"
done
"$OTOOL" -L "$GHIDRA_NATIVES/sleigh" > "$T/loads"
if grep -q 'libz' "$T/loads"; then fail "sleigh loads libz; it must use the bundled zlib"; fi

# The bytes do not depend on where the source was extracted: every upstream path a program records (an
# assert's __FILE__) is under /ghidra-src, and none names GHIDRA_SRC
roots=
if [ -n "${GHIDRA_SRC:-}" ]; then
  roots="$(cd "$GHIDRA_SRC" && pwd) $(cd "$GHIDRA_SRC" && pwd -P)" || fail "no source tree $GHIDRA_SRC"
fi
for p in $PROGRAMS; do
  LC_ALL=C tr -c '[:print:]' '\n' < "$GHIDRA_NATIVES/$p" > "$T/$p.strings"
  if grep -E '/(Ghidra/Features|GPL/DemanglerGnu)/' "$T/$p.strings" | grep -v '^/ghidra-src/' > "$T/bad"; then
    fail "$p records source paths not under /ghidra-src: $(head -3 "$T/bad")"
  fi
  for r in $roots; do
    if grep -qF "$r" "$T/$p.strings"; then fail "$p records the source tree $r"; fi
  done
done
# lzfse records such paths; without one the check above would pass on anything
grep -q '^/ghidra-src/Ghidra/' "$T/lzfse.strings" || fail "lzfse records no /ghidra-src path"

if [ "$(uname -s)" != Darwin ] || [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ]; then
  echo "natives-test: PASS (static half only: not an Intel Mac, so nothing was run)"
  exit 0
fi

[ -n "${GHIDRA_SRC:-}" ] || fail "GHIDRA_SRC is unset: running sleigh needs a SLEIGH spec from upstream's tree"
for p in demangler_gnu_v2_41 demangler_gnu_v2_24; do
  got="$(echo _ZN3foo3barEv | "$GHIDRA_NATIVES/$p")" || fail "$p exited non-zero"
  [ "$got" = 'foo::bar()' ] || fail "$p printed '$got', not 'foo::bar()'"
done
printf hello | "$GHIDRA_NATIVES/lzfse" -encode > "$T/hello.lzfse" || fail "lzfse -encode failed"
got="$("$GHIDRA_NATIVES/lzfse" -decode < "$T/hello.lzfse")" || fail "lzfse -decode failed"
[ "$got" = hello ] || fail "lzfse round trip printed '$got', not 'hello'"
spec="$GHIDRA_SRC/Ghidra/Processors/Toy/data/languages/toy_be.slaspec"
[ -f "$spec" ] || fail "no $spec"
"$GHIDRA_NATIVES/sleigh" "$spec" "$T/toy_be.sla" > "$T/sleigh.log" 2>&1 \
  || fail "sleigh failed on toy_be.slaspec: $(cat "$T/sleigh.log")"
[ -s "$T/toy_be.sla" ] || fail "sleigh wrote no toy_be.sla"

echo "natives-test: PASS"
