#!/bin/sh
# platform: host-agnostic
#   usage: sh build/stage-tree.sh ZIP NATIVES DEST
#          Creates DEST, which must not exist, as the Ghidra tree to install: the release ZIP's
#          ghidra_*_PUBLIC/ contents, without any os/ directory but mac_x86_64, plus the five programs
#          build/build-natives.sh wrote to NATIVES.
# spec: tests/stage-tree-test.sh
set -eu
umask 022
fail() { echo "stage-tree: $*" >&2; exit 1; }
[ $# -eq 3 ] || { echo "usage: sh build/stage-tree.sh ZIP NATIVES DEST" >&2; exit 2; }
zip=$1; natives=$2; dest=$3

placed='Ghidra/Features/Decompiler/os/mac_x86_64/decompile
Ghidra/Features/Decompiler/os/mac_x86_64/sleigh
GPL/DemanglerGnu/os/mac_x86_64/demangler_gnu_v2_24
GPL/DemanglerGnu/os/mac_x86_64/demangler_gnu_v2_41
Ghidra/Features/FileFormats/os/mac_x86_64/lzfse'

[ ! -e "$dest" ] && [ ! -L "$dest" ] || fail "$dest already exists"
[ -f "$zip" ] || fail "no zip $zip"
for p in $placed; do
  [ -f "$natives/${p##*/}" ] || fail "no native ${p##*/} in $natives"
done

parent="$(dirname "$dest")"
mkdir -p "$parent"
work="$(mktemp -d "$parent/.stage-tree.XXXXXX")" || fail "no scratch directory in $parent"
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM

unzip -q "$zip" -d "$work/zip" || fail "could not extract $zip"
n=0
for d in "$work/zip"/ghidra_*_PUBLIC; do
  [ -d "$d" ] || continue
  tree=$d; n=$((n + 1))
done
[ "$n" = 1 ] || fail "$zip must hold exactly one top-level ghidra_*_PUBLIC/ directory, not $n"

find "$tree" -type d -name os > "$work/os-dirs" || fail "could not list the os/ directories"
while IFS= read -r os; do
  for d in "$os"/*; do
    [ -d "$d" ] || continue
    [ "${d##*/}" = mac_x86_64 ] || rm -rf "$d"
  done
done < "$work/os-dirs"

for p in $placed; do
  mkdir -p "$tree/${p%/*}"
  cp "$natives/${p##*/}" "$tree/$p"
  chmod 755 "$tree/$p"
done

mv "$tree" "$dest"
