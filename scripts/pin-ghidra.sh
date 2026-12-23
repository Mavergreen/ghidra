#!/bin/sh
# platform: host-agnostic
#   usage: sh scripts/pin-ghidra.sh [--check]
#          Fills the pins Renovate cannot compute, from components/ghidra/version's TAG: ZIP (the
#          release's one .zip asset), ZIP_SHA256 (the release body's SHA-256: line, only once the
#          downloaded asset hashes to it), DIGEST (the commit the tag peels to), then SRC_SHA256
#          (scripts/pin-source-tarball.sh). Any failure leaves the file as it was. --check writes
#          nothing and downloads no zip: it fails when ZIP, ZIP_SHA256 (as the release body states it)
#          or DIGEST is not what TAG's release and tag say, naming each.
#          Made for the pins bot's Linux runner: it needs jq and curl, beside shipyard.
#          GH_TOKEN, when set, authenticates the api.github.com requests. GHIDRA_API_URL replaces
#          https://api.github.com/repos/<owner>/<repo>, and GHIDRA_RELEASES_URL replaces
#          $REPO/releases/download, as in build/fetch-ghidra.sh.
#          Exits: 0 the pins are written or current; 3 --check found a stale pin; 1 any failure;
#          2 usage; 130/143 on INT/TERM.
# spec: tests/pin-ghidra-test.sh
set -eu
CHECK=0
case "$#:${1:-}" in
  0:) ;;
  1:--check) CHECK=1 ;;
  *) echo "usage: sh scripts/pin-ghidra.sh [--check]" >&2; exit 2 ;;
esac
T=""; NEW=""; RESTORE=0; want=""
HERE="$(cd "$(dirname "$0")/.." && pwd)"
PINFILE="$HERE/components/ghidra/version"
cleanup() {
  [ "$RESTORE" = 0 ] || cp "$T/before" "$PINFILE" || echo "pin-ghidra: could not restore components/ghidra/version" >&2
  [ -z "$T" ] || rm -rf "$T"
  [ -z "$NEW" ] || rm -f "$NEW"
}
# platform: a fatal shell error exits 2 in dash and reads as 0 in bash 3.2's EXIT trap, so any status
#           this script did not choose becomes 1.
trap 'rc=$?; cleanup; [ "$rc" = "$want" ] || rc=1; exit "$rc"' EXIT
trap 'want=130; exit 130' INT
trap 'want=143; exit 143' TERM
finish() { want=$1; exit "$1"; }
fail() { echo "pin-ghidra: $*" >&2; finish 1; }
pin() { sed -n "s/^$1=//p" "$PINFILE"; }

for k in REPO TAG ZIP ZIP_SHA256 DIGEST SRC_SHA256; do
  grep -q "^$k=" "$PINFILE" || fail "components/ghidra/version has no $k=... line"
done
REPOURL="$(pin REPO)"; TAG="$(pin TAG)"
sh "$HERE/build/derive-upstream-version.sh" > /dev/null || fail "components/ghidra/version's TAG is not usable"
. "$HERE/build/msc.sh"
. "$SHIPYARD/mavericks_fetch.sh"
T="$(mktemp -d "${TMPDIR:-/tmp}/pin-ghidra.XXXXXX")"
API="${GHIDRA_API_URL:-https://api.github.com/repos/${REPOURL#https://github.com/}}"

api() {  # api <path under $API> <out>
  case "$API" in
    https://api.github.com/*)
      if [ -n "${GH_TOKEN:-}" ]; then
        printf 'header = "Authorization: Bearer %s"\n' "$GH_TOKEN" \
          | curl -fsSL --retry 3 -K - -o "$2" "$API/$1" || fail "could not fetch $API/$1"
        return 0
      fi ;;
  esac
  shipyard_curl "$API/$1" "$2" || fail "could not fetch $API/$1"
}
json() { jq -er "$1" "$2" || fail "no $1 in the answer to $3"; }

api "releases/tags/$TAG" "$T/release.json"
got="$(json .tag_name "$T/release.json" "releases/tags/$TAG")"
[ "$got" = "$TAG" ] || fail "asked for release $TAG, got $got"
jq -r '.assets[].name | select(endswith(".zip"))' "$T/release.json" > "$T/zips" || fail "could not list $TAG's assets"
n="$(wc -l < "$T/zips" | tr -d ' ')"
[ "$n" = 1 ] || fail "release $TAG has $n .zip assets, not exactly one: $(tr '\n' ' ' < "$T/zips")"
ZIP="$(cat "$T/zips")"
# platform: components/ghidra/version is read with `.`, so a name from the network is held to characters
#           a shell takes literally.
case "$ZIP" in
  *[!A-Za-z0-9._-]*|[.-]*) fail "release $TAG's .zip asset has a name this will not write: $ZIP" ;;
esac

jq -r '.body // ""' "$T/release.json" > "$T/body" || fail "could not read $TAG's release body"
grep -o 'SHA-256: `[0-9a-f]\{64\}`' "$T/body" > "$T/shas" || :
n="$(wc -l < "$T/shas" | tr -d ' ')"
[ "$n" != 0 ] || fail "release $TAG's body has no 'SHA-256: \`<64 hex>\`' line, so nothing vouches for $ZIP"
[ "$n" = 1 ] || fail "release $TAG's body has $n SHA-256 lines, so which one is $ZIP's is a guess"
stated="$(cut -d'`' -f2 "$T/shas")"

api "git/ref/tags/$TAG" "$T/obj.json"
hops=0
while :; do
  type="$(json .object.type "$T/obj.json" "the tag $TAG")"
  DIGEST="$(json .object.sha "$T/obj.json" "the tag $TAG")"
  case "$DIGEST" in *[!0-9a-f]*) fail "tag $TAG does not peel to a commit: '$DIGEST' is no object name" ;; esac
  [ "${#DIGEST}" = 40 ] || fail "tag $TAG does not peel to a commit: '$DIGEST' is no object name"
  case "$type" in
    commit) break ;;
    tag) hops=$((hops + 1)); [ "$hops" -le 5 ] || fail "tag $TAG does not peel to a commit: too many tags of tags"
         api "git/tags/$DIGEST" "$T/obj.json" ;;
    *) fail "tag $TAG does not peel to a commit: it names a $type" ;;
  esac
done

if [ "$CHECK" = 1 ]; then
  stale=""
  [ "$(pin ZIP)" = "$ZIP" ] || stale="$stale ZIP is $(pin ZIP), but release $TAG's .zip asset is $ZIP;"
  [ "$(pin ZIP_SHA256)" = "$stated" ] || stale="$stale ZIP_SHA256 is $(pin ZIP_SHA256), but release $TAG's body says $stated;"
  [ "$(pin DIGEST)" = "$DIGEST" ] || stale="$stale DIGEST is $(pin DIGEST), but tag $TAG peels to $DIGEST;"
  [ -z "$stale" ] || { echo "pin-ghidra: components/ghidra/version:$stale run sh scripts/pin-ghidra.sh and commit it" >&2; finish 3; }
  echo "components/ghidra/version: ZIP, ZIP_SHA256 and DIGEST are TAG $TAG's"
  finish 0
fi

url="${GHIDRA_RELEASES_URL:-$REPOURL/releases/download}/$TAG/$ZIP"
echo "==> ZIP_SHA256: $url"
shipyard_curl "$url" "$T/asset.zip" || fail "could not fetch $url"
sha="$(shasum -a 256 < "$T/asset.zip" | cut -c1-64)"
[ "$sha" = "$stated" ] || fail "$ZIP hashes to $sha, but release $TAG's body says $stated"
rm "$T/asset.zip"

cp "$PINFILE" "$T/before"
awk -v zip="$ZIP" -v sha="$sha" -v digest="$DIGEST" '
  index($0, "ZIP=") == 1 { $0 = "ZIP=" zip }
  index($0, "ZIP_SHA256=") == 1 { $0 = "ZIP_SHA256=" sha }
  index($0, "DIGEST=") == 1 { $0 = "DIGEST=" digest }
  { print }' "$T/before" > "$T/next" || fail "could not rewrite components/ghidra/version"
NEW="$PINFILE.new.$$"
cp "$T/next" "$NEW" || fail "could not write components/ghidra/version"
RESTORE=1
mv "$NEW" "$PINFILE" || fail "could not write components/ghidra/version"
sh "$HERE/scripts/pin-source-tarball.sh" || fail "scripts/pin-source-tarball.sh could not write SRC_SHA256"
RESTORE=0
echo "components/ghidra/version: ZIP=$ZIP ZIP_SHA256=$sha DIGEST=$DIGEST"
finish 0
