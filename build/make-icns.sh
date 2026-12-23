#!/bin/sh
# platform: host-agnostic
#   usage: sh build/make-icns.sh ICO OUT.icns
#          Wraps the 128, 256 and 512px PNG images of ICO, unchanged, as the ic07, ic08 and ic09 chunks
#          of OUT.icns. BMP images and other sizes are left out. Exit 1, naming what ICO holds, when it
#          has no such PNG.
# spec: tests/app-test.sh
set -eu
fail() { echo "make-icns: $*" >&2; exit 1; }
[ $# -eq 2 ] || { echo "usage: sh build/make-icns.sh ICO OUT.icns" >&2; exit 2; }
ico=$1; out=$2
[ -f "$ico" ] || fail "no icon $ico"
size=$(($(wc -c < "$ico")))

work="$(mktemp -d "${TMPDIR:-/tmp}/make-icns.XXXXXX")" || fail "no scratch directory"
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM

bytes() {  # bytes <offset> <count>: those bytes of ICO, in decimal
  [ $(($1 + $2)) -le "$size" ] || fail "$ico is truncated: $2 bytes wanted at $1 of $size"
  od -An -v -tu1 -j "$1" -N "$2" "$ico" | tr '\n' ' '
}
le() {  # le <offset> <count>
  b="$(bytes "$1" "$2")" || exit 1
  v=0; m=1
  for i in $b; do v=$((v + i * m)); m=$((m * 256)); done
  echo "$v"
}
be32() {
  for i in $(($1 / 16777216)) $(($1 / 65536 % 256)) $(($1 / 256 % 256)) $(($1 % 256)); do
    printf "\\$(printf '%03o' "$i")"
  done
}

[ "$(le 0 4)" = 65536 ] || fail "$ico is not an .ico"
count="$(le 4 2)"
held=; n=0
while [ "$n" -lt "$count" ]; do
  entry=$((6 + 16 * n)); n=$((n + 1))
  len="$(le $((entry + 8)) 4)"
  off="$(le $((entry + 12)) 4)"
  [ $((off + len)) -le "$size" ] || fail "$ico is truncated: image $n runs past its end"
  head="$(bytes "$off" 8)"
  if [ "$(echo $head)" != "137 80 78 71 13 10 26 10" ]; then
    w="$(le "$entry" 1)"; [ "$w" != 0 ] || w=256
    held="$held ${w}px BMP,"
    continue
  fi
  w=0
  for i in $(bytes $((off + 16)) 4); do w=$((w * 256 + i)); done
  held="$held ${w}px PNG,"
  case "$w" in
    128) type=ic07 ;;
    256) type=ic08 ;;
    512) type=ic09 ;;
    *) continue ;;
  esac
  dd if="$ico" of="$work/png" bs=1 skip="$off" count="$len" 2>/dev/null || fail "could not extract image $n"
  [ $(($(wc -c < "$work/png"))) = "$len" ] || fail "short read of image $n"
  { printf %s "$type"; be32 $((len + 8)); cat "$work/png"; } > "$work/$type"
done

set --
for type in ic07 ic08 ic09; do
  [ ! -f "$work/$type" ] || set -- "$@" "$work/$type"
done
held=${held%,}
[ $# -gt 0 ] || fail "$ico has no 128, 256 or 512px PNG; it holds:${held:- nothing}"
cat "$@" > "$work/chunks"
{ printf icns; be32 $(($(wc -c < "$work/chunks") + 8)); cat "$work/chunks"; } > "$work/icns"
mv "$work/icns" "$out"
chmod 644 "$out"
