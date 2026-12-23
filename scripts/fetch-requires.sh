#!/bin/sh
# platform: host-agnostic
#   usage: sh scripts/fetch-requires.sh PKG DIR
#          Fetches into DIR, for a bare x86_64 Mac OS X 10.9 guest, what PKG's manifest requires (its
#          requires array: SHORT or SHORT>=FLOOR), each at its latest release, and all they require,
#          with shipyard's install-products.sh --fetch-to, which writes DIR/install.sh for the guest to
#          run. A latest release below its FLOOR, a manifest that cannot be read or requires nothing,
#          and any lookup that fails, fail. GH_TOKEN authenticates gh.
# spec: tests/fetch-requires-test.sh
set -eu
[ $# -eq 2 ] || { echo "usage: sh scripts/fetch-requires.sh PKG DIR" >&2; exit 2; }
PKG=$1; DIR=$2
die() { echo "fetch-requires: $*" >&2; exit 1; }
[ -n "${SHIPYARD_SCRIPTS:-}" ] || die "SHIPYARD_SCRIPTS is unset"
[ -f "$PKG" ] || die "no pkg $PKG"
. "$SHIPYARD_SCRIPTS/lib/vercmp.sh"
x="$(mktemp -d "${TMPDIR:-/tmp}/fetch-requires.XXXXXX")"
trap 'rm -rf "$x"' EXIT
sh "$SHIPYARD_SCRIPTS/pkg_read.sh" expand "$PKG" "$x/pkg" > /dev/null || die "could not expand $PKG"
set --
n=0
while :; do
  rc=0
  r="$(sh "$SHIPYARD_SCRIPTS/pkg_read.sh" plist "$x/pkg" "requires:$n" 2> "$x/err")" || rc=$?
  if [ "$rc" -ne 0 ]; then
    grep -qF "has no scalar requires:$n" "$x/err" && break
    cat "$x/err" >&2
    die "could not read requires:$n from $PKG's manifest"
  fi
  [ -n "$r" ] || die "$PKG's manifest has an empty requires:$n"
  case "$r" in
    *'>='*) s=${r%%>=*}; floor=${r#*>=} ;;
    *) s=$r; floor= ;;
  esac
  repo="$(sh "$SHIPYARD_SCRIPTS/product-name.sh" repo "$s")" || die "$s is not in shipyard's registry"
  tag="$(gh api "repos/Mavergreen/$repo/releases/latest" --jq .tag_name)" && [ -n "$tag" ] \
    || die "could not find Mavergreen/$repo's latest release"
  if [ -n "$floor" ]; then
    c="$(mavergreen_vercmp "$tag" "$floor")" || die "cannot order $s's latest release $tag against its floor $floor"
    [ "$c" -ge 0 ] || die "$s's latest release $tag is below the floor $floor that $PKG requires"
  fi
  set -- "$@" "$s@$tag"
  n=$((n + 1))
done
[ $# -gt 0 ] || die "$PKG's manifest requires nothing, but Ghidra runs on jdk25"
echo "fetch-requires: $PKG requires $*" >&2
sh "$SHIPYARD_SCRIPTS/install-products.sh" --fetch-to "$DIR" "$@"
