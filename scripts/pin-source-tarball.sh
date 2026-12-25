#!/bin/sh
# platform: host-agnostic
#   usage: sh scripts/pin-source-tarball.sh [--check]
#          Writes into components/ghidra/version, as SRC_SHA256, the SHA-256 of GitHub's tarball of
#          the pinned commit (DIGEST), by which build/fetch-ghidra.sh verifies the source it fetches.
#          Run it when TAG and DIGEST move. Where git runs, a hash is written only for a tarball that
#          holds exactly its commit's files (cloned with shipyard's clone_pinned.sh and compared);
#          without git it says the tree was not compared. --check writes nothing, and fails when the
#          pin is not its tarball's SHA-256.
#          Exits: 0 the pin is current (or was just written); 3 --check found a stale pin; 1 any
#          failure; 2 usage; 130/143 on INT/TERM.
# spec: tests/pin-source-tarball-test.sh
set -eu
CHECK=0
case "$#:${1:-}" in
  0:) ;;
  1:--check) CHECK=1 ;;
  *) echo "usage: sh scripts/pin-source-tarball.sh [--check]" >&2; exit 2 ;;
esac
T=""; NEW=""; want=""
# platform: a fatal shell error exits 2 in dash and reads as 0 in bash 3.2's EXIT trap, so any status
#           this script did not choose becomes 1.
trap 'rc=$?; [ -z "$T" ] || rm -rf "$T"; [ -z "$NEW" ] || rm -f "$NEW"; [ "$rc" = "$want" ] || rc=1; exit "$rc"' EXIT
trap 'want=130; exit 130' INT
trap 'want=143; exit 143' TERM
finish() { want=$1; exit "$1"; }
fail() { echo "FAIL: $*" >&2; finish 1; }
HERE="$(cd "$(dirname "$0")/.." && pwd)"
PINFILE="$HERE/components/ghidra/version"
. "$PINFILE"
. "$HERE/build/msc.sh"
for f in mavericks_fetch.sh fetch_pinned_source.sh clone_pinned.sh; do
  [ -f "$SHIPYARD/$f" ] || fail "the shipyard at $SHIPYARD has no $f: install a current shipyard pkg"
done
. "$SHIPYARD/mavericks_fetch.sh"
grep -q '^SRC_SHA256=[0-9a-f]*$' "$PINFILE" || fail "components/ghidra/version has no SRC_SHA256=... line"
T="$(mktemp -d "${TMPDIR:-/tmp}/pin-source-tarball.XXXXXX")"
NEW="$PINFILE.new.$$"
url="$(sh "$SHIPYARD/fetch_pinned_source.sh" --url "$REPO" "$DIGEST")" || fail "shipyard has no tarball URL for $REPO at '$DIGEST'"
echo "==> SRC_SHA256: $url"
shipyard_curl "$url" "$T/src.tar.gz" || fail "could not fetch $url"
sha="$(shasum -a 256 < "$T/src.tar.gz" | cut -c1-64)"
# platform: OS X 10.9's /usr/bin/git is a Command Line Tools stub, there whether or not they are installed.
if git --version >/dev/null 2>&1; then
  mkdir -p "$T/x" && tar xzf "$T/src.tar.gz" -C "$T/x" || fail "could not extract $url"
  top="$(ls -A "$T/x")"
  [ -d "$T/x/$top" ] && [ "$(printf '%s\n' "$top" | wc -l | tr -d ' ')" = 1 ] || fail "$url holds more than one directory: $top"
  tree="$T/x/$top"
  # platform: git status never looks at an entry named .git and never reports an empty directory, so a
  #           tarball could carry either unseen.
  extra="$(find "$tree" \( -name .git -o -type d -empty \) -print | head -5)"
  [ -z "$extra" ] || { printf '%s\n' "$extra" >&2; fail "$url is not commit $DIGEST's tree: it holds the .git or empty directory above"; }
  sh "$SHIPYARD/clone_pinned.sh" "$REPO" "$TAG" "$DIGEST" "$T/clone" || fail "could not clone $REPO at $DIGEST"
  # platform: a macOS clone's own core.ignorecase=true would pass a name that differs only in case;
  #           these settings make the comparison the same on every host.
  diffs="$(git -c core.precomposeunicode=false -c core.ignorecase=false -c core.autocrlf=false -c core.fileMode=true \
    -c core.symlinks=true --git-dir="$T/clone/.git" --work-tree="$tree" status --porcelain --untracked-files=all --ignored)" \
    || fail "git could not compare $url with commit $DIGEST"
  [ -z "$diffs" ] || { printf '%s\n' "$diffs" | head -20 >&2; fail "$url is not commit $DIGEST's tree (the differences above)"; }
  echo "    $sha (the commit's tree, file for file)"
else
  echo "    $sha (no git that runs: not compared with the commit's tree)" >&2
fi
if [ "$CHECK" = 1 ]; then
  [ "$SRC_SHA256" = "$sha" ] || { echo "FAIL: components/ghidra/version's SRC_SHA256 is $SRC_SHA256, but $url is $sha -- run sh scripts/pin-source-tarball.sh and commit it" >&2; finish 3; }
  finish 0
fi
if [ "$SRC_SHA256" = "$sha" ]; then echo "components/ghidra/version: unchanged"; finish 0; fi
awk -v v="$sha" 'index($0, "SRC_SHA256=") == 1 { $0 = "SRC_SHA256=" v } { print }' "$PINFILE" > "$T/next" \
  && grep -q "^SRC_SHA256=$sha\$" "$T/next" || fail "could not write SRC_SHA256"
cp "$T/next" "$NEW" && mv "$NEW" "$PINFILE" || fail "could not write components/ghidra/version"
echo "components/ghidra/version: wrote SRC_SHA256"
finish 0
