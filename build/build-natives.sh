#!/bin/sh
# platform: host-agnostic
#   usage: sh build/build-natives.sh SRC OUTDIR
#          Compiles the five native programs of build/natives.list from the upstream source tree SRC
#          into OUTDIR, for x86_64 Mac OS X 10.9, and runs shipyard's compat guard on them. Objects go
#          under ${MAVERICKS_BUILD_ROOT:-${TMPDIR:-/tmp}/mm-build}.
# spec: tests/natives-test.sh
set -eu
SELF="$(cd "$(dirname "$0")" && pwd)"
[ $# -eq 2 ] || { echo "usage: sh build/build-natives.sh SRC OUTDIR" >&2; exit 2; }
MAVERICKS_ROOT="$(cd "$SELF/.." && pwd)"; export MAVERICKS_ROOT
fail() { echo "build-natives: $*" >&2; exit 1; }
[ -d "$1" ] || fail "no source tree $1"
src="$(cd "$1" && pwd)"
mkdir -p "$2"
out="$(cd "$2" && pwd)"
. "$SELF/msc.sh"
LC_ALL=C; export LC_ALL
SOURCE_DATE_EPOCH="$(sh "$SHIPYARD/source-date-epoch.sh")" || fail "no SOURCE_DATE_EPOCH"
export SOURCE_DATE_EPOCH
env_lines="$(sh "$SHIPYARD/cc-env.sh" --sh --arch x86_64 "$MAVERICKS_ROOT/components/clang22")" || fail "cc-env.sh failed"
eval "$env_lines"

tmp="${TMPDIR:-/tmp}"
work="${MAVERICKS_BUILD_ROOT:-${tmp%/}/mm-build}/ghidra-natives"
list="$SELF/natives.list"

flags_of() {  # flags_of <program> <c|cpp>
  awk -v p="$1" -v l="$2" '$1 == p && $2 == "flags" && $3 == l { for (i = 4; i <= NF; i++) printf " %s", $i }' "$list"
}

build() {  # build <program>
  prog=$1
  obj="$work/$prog"
  rm -rf "$obj"; mkdir -p "$obj"
  awk -v p="$prog" '$1 == p && $2 == "include" { print $3 }' "$list" > "$obj/includes"
  awk -v p="$prog" '$1 == p && ($2 == "c" || $2 == "cpp") { print $2, $3, $4 }' "$list" > "$obj/sources"
  [ -s "$obj/sources" ] || fail "$prog has no sources in $list"
  set --
  while read -r dir; do set -- "$@" "-I$src/$dir"; done < "$obj/includes"
  # platform: asserts record __FILE__, so without this the bytes change with where SRC was extracted,
  #           and a Linux build differs from a 10.9 one
  set -- "$@" "-ffile-prefix-map=$src=/ghidra-src"
  cflags="$CFLAGS$(flags_of "$prog" c)"
  cxxflags="$CXXFLAGS$(flags_of "$prog" cpp)"
  # platform: clang 22 warns (-Wdeprecated-non-prototype, its only warning here) on upstream's K&R C in the
  #           demanglers; the flag leaves the programs' bytes as they were (sha256 compared on 10.9.5). It
  #           is not in natives.list, which holds upstream's recipe and nothing else.
  case $prog in demangler_gnu_*) cflags="$cflags -Wno-deprecated-non-prototype" ;; esac
  link=$CC
  n=1000
  echo "build-natives: compiling $prog"
  while read -r lang dir pattern; do
    case "$lang" in
      c) compiler=$CC; flags=$cflags ;;
      cpp) compiler=$CXX; flags=$cxxflags; link=$CXX ;;
    esac
    # platform: $pattern is left unquoted so that a "*.c" record expands
    for f in "$src/$dir"/$pattern; do
      [ -f "$f" ] || fail "$prog: no source $dir/$pattern in $src"
      n=$((n + 1))
      # shellcheck disable=SC2086  # the flags are space-separated words by construction
      "$compiler" $flags "$@" -c "$f" -o "$obj/$n.${f##*/}.o" < /dev/null || fail "$prog: compiling $f failed"
    done
  done < "$obj/sources"
  # platform: linked from inside $obj with bare names, so the link order is the list's and no build
  #           path reaches the linker's arguments
  # shellcheck disable=SC2086
  ( cd "$obj" && "$link" $LDFLAGS -o "$out/$prog" ./*.o ) || fail "linking $prog failed"
}

for p in decompile sleigh demangler_gnu_v2_24 demangler_gnu_v2_41 lzfse; do
  build "$p"
done

MAVERICKS_ALLOW_ARCHS=x86_64 MAVERICKS_DEVIATIONS_ROOT="$MAVERICKS_ROOT" MAVERICKS_REQUIRE_DEFINED_SYMBOLS= \
  sh "$SHIPYARD/assert_binary_compatible.sh" "$out/decompile" "$out/sleigh" "$out/demangler_gnu_v2_24" \
  "$out/demangler_gnu_v2_41" "$out/lzfse" || fail "the compat guard refused the natives"
echo "build-natives: built into $out"
