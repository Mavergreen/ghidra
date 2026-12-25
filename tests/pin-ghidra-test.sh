#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/pin-ghidra-test.sh
#          scripts/pin-ghidra.sh against fixture release-API JSON and a fixture asset served as file://
#          (the release body is a real upstream one, its hash replaced): it writes ZIP,
#          ZIP_SHA256, DIGEST and, by pin-source-tarball.sh's stand-in, SRC_SHA256; every refusal
#          names its cause and leaves the pin file as it was.
# spec: scripts/pin-ghidra.sh
set -eu
REPO="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "pin-ghidra-test: FAIL: $*" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "no jq -- skipping"; exit 77; }
T="$(mktemp -d "${TMPDIR:-/tmp}/pin-ghidra.XXXXXX")"
trap 'rm -rf "$T"' EXIT
T="$(CDPATH='' cd -P -- "$T" && pwd -P)"
SHIPYARD_REAL="$(. "$REPO/build/msc.sh" && echo "$SHIPYARD")"
R="$T/repo"; A="$T/api"; D="$T/dl/Ghidra_9.9_build"
mkdir -p "$R/scripts" "$R/build" "$R/components/ghidra" "$T/shipyard" "$A/releases/tags" "$A/git/ref/tags" "$A/git/tags" "$D" "$T/tmp" "$T/bin"
cp "$SHIPYARD_REAL/mavericks_fetch.sh" "$T/shipyard/"
cp "$REPO/scripts/pin-ghidra.sh" "$REPO/scripts/pin-shape.sh" "$R/scripts/"; cp "$REPO/build/msc.sh" "$REPO/build/derive-upstream-version.sh" "$R/build/"
# platform: pin-source-tarball.sh fetches and clones; its own test covers it, so a stand-in writes the pin
cat > "$R/scripts/pin-source-tarball.sh" <<'STUB'
#!/bin/sh
[ "${STUB_SRC_FAIL:-0}" = 0 ] || exit 1
p="$(dirname "$0")/../components/ghidra/version"
d="$(sed -n 's/^DIGEST=//p' "$p")"
sed "s/^SRC_SHA256=.*/SRC_SHA256=$d$(echo "$d" | cut -c1-24)/" "$p" > "$p.stub" && mv "$p.stub" "$p"
STUB
V="$R/components/ghidra/version"
C=1111111111111111111111111111111111111111
O=2222222222222222222222222222222222222222
Z=0000000000000000000000000000000000000000000000000000000000000000
ZIPN=ghidra_9.9_PUBLIC_20300101.zip
printf 'zip bytes\n' > "$D/$ZIPN"
H="$(shasum -a 256 < "$D/$ZIPN" | cut -c1-64)"
BODY="$REPO/tests/fixtures/ghidra-release-body.md"
real="$(sed -n 's/.*SHA-256: `\([0-9a-f]*\)`.*/\1/p' "$BODY")"
[ "${#real}" = 64 ] || fail "the fixture body has no SHA-256 line"
body() { sed "s/$real/$1/" "$BODY"; }
release() {  # release <body> <asset name>...
  _b="$1"; shift
  for n in "$@"; do printf '%s\n' "$n"; done | jq -R '{name: .}' | jq -s --arg b "$_b" \
    '{tag_name: "Ghidra_9.9_build", body: $b, assets: .}' > "$A/releases/tags/Ghidra_9.9_build"
}
ref() {  # ref <type> <sha>
  printf '{"ref":"refs/tags/Ghidra_9.9_build","object":{"type":"%s","sha":"%s"}}\n' "$1" "$2" > "$A/git/ref/tags/Ghidra_9.9_build"
}
pinfile() {
  printf 'REPO=https://github.com/NationalSecurityAgency/ghidra\nTAG=Ghidra_9.9_build\nZIP=old.zip\nZIP_SHA256=%s\nDIGEST=%s\nSRC_SHA256=%s\n' \
    "$Z" "$O" "$Z" > "$V"
  cp "$V" "$T/before"
}
good() { release "$(body "$H")" "$ZIPN" notes.txt; ref commit "$C"; pinfile; }
run() {
  rc=0
  TMPDIR="$T/tmp" SHIPYARD_SCRIPTS="$T/shipyard" SHIPYARD_FETCH_TRIES=1 GH_TOKEN= \
    GHIDRA_API_URL="file://$A" GHIDRA_RELEASES_URL="file://$T/dl" \
    sh "$R/scripts/pin-ghidra.sh" "$@" > "$T/out" 2>&1 || rc=$?
}
clean() {
  [ -z "$(ls -A "$T/tmp")" ] || fail "$1: left $(ls -A "$T/tmp") in TMPDIR"
  [ "$(ls -A "$R/components/ghidra")" = version ] || fail "$1: left $(ls -A "$R/components/ghidra")"
}
refused() {  # refused <what> <text the message holds>...
  run; [ "$rc" = 1 ] || fail "$1: exit $rc, not 1: $(cat "$T/out")"
  _w="$1"; shift
  for m in "$@"; do grep -qF -- "$m" "$T/out" || fail "$_w: did not say [$m]: $(cat "$T/out")"; done
  cmp -s "$T/before" "$V" || fail "$_w: changed the pin file: $(cat "$V")"
  clean "$_w"
}
written() {  # written <what>
  grep -qx "ZIP=$ZIPN" "$V" && grep -qx "ZIP_SHA256=$H" "$V" && grep -qx "DIGEST=$C" "$V" \
    && grep -qx "SRC_SHA256=${C}111111111111111111111111" "$V" || fail "$1: wrote $(cat "$V")"
  [ "$(diff "$T/before" "$V" | grep -c '^>')" = 4 ] || fail "$1: changed more than four lines: $(diff "$T/before" "$V")"
  clean "$1"
}

good
run --bogus; [ "$rc" = 2 ] || fail "usage: exit $rc"
cmp -s "$T/before" "$V" || fail "a usage error wrote the pin file"
run; [ "$rc" = 0 ] || fail "happy path: exit $rc: $(cat "$T/out")"
written "happy path"

good; ref tag "$O"
printf '{"object":{"type":"commit","sha":"%s"}}\n' "$C" > "$A/git/tags/$O"
run; [ "$rc" = 0 ] || fail "annotated tag: exit $rc: $(cat "$T/out")"
written "annotated tag"

good; release "$(body "$H")" notes.txt
refused "no .zip asset" "0 .zip assets" Ghidra_9.9_build
good; release "$(body "$H")" "$ZIPN" extra.zip
refused "two .zip assets" "2 .zip assets" "$ZIPN" extra.zip
good; release "$(body "$H")" 'a b.zip'
refused "a .zip name a shell would read" "a name this will not write: a b.zip"
good; release "$(body "$H")" 'x$(touch pwned).zip'
refused "a .zip name with a command in it" 'a name this will not write: x$(touch pwned).zip'
good; release "$(body "$H" | grep -v 'SHA-256')" "$ZIPN"
refused "a body without SHA-256" 'SHA-256: `<64 hex>`'
good; release "$(body "${H}0")" "$ZIPN"
refused "a 65-digit hash" 'SHA-256: `<64 hex>`'
good; release "$(body "$H"; printf 'SHA-256: `%s`\n' "$Z")" "$ZIPN"
refused "two hashes" "2 SHA-256"
good; release "$(body "$Z")" "$ZIPN"
refused "a hash mismatch" "$Z" "$H"
good; ref tree "$C"
refused "a tag naming a tree" "does not peel to a commit" tree
good; ref tag "$O"; printf '{"object":{"type":"blob","sha":"%s"}}\n' "$C" > "$A/git/tags/$O"
refused "an annotated tag of a blob" "does not peel to a commit" blob
good; ref commit 1234
refused "a short commit" "does not peel to a commit"
good; rm "$A/git/ref/tags/Ghidra_9.9_build"
refused "a missing tag ref" "could not fetch"
good; rm "$A/releases/tags/Ghidra_9.9_build"
refused "a missing release" "could not fetch"
good; mv "$D/$ZIPN" "$T/gone"
refused "a missing asset" "could not fetch"
mv "$T/gone" "$D/$ZIPN"
good; export STUB_SRC_FAIL=1
refused "a failed source pin" "pin-source-tarball.sh"
unset STUB_SRC_FAIL
good; sed 's/^TAG=.*/TAG=Ghidra_9.9_build;id/' "$V" > "$T/p"; cp "$T/p" "$V"; cp "$V" "$T/before"
refused "a TAG that is no release tag" "not a Ghidra release tag"
good; grep -v '^DIGEST=' "$V" > "$T/p"; cp "$T/p" "$V"; cp "$V" "$T/before"
refused "a pin file without DIGEST" "DIGEST="

echo "-- --check writes nothing, downloads no zip, and names each stale pin"
current() {  # current <ZIP> <ZIP_SHA256> <DIGEST>
  printf 'REPO=https://github.com/NationalSecurityAgency/ghidra\nTAG=Ghidra_9.9_build\nZIP=%s\nZIP_SHA256=%s\nDIGEST=%s\nSRC_SHA256=%s\n' \
    "$1" "$2" "$3" "$Z" > "$V"
  cp "$V" "$T/before"
}
checked() {  # checked <what> <exit> <text the message holds>...
  run --check; [ "$rc" = "$2" ] || fail "$1: exit $rc, not $2: $(cat "$T/out")"
  _w="$1"; shift 2
  for m in "$@"; do grep -qF -- "$m" "$T/out" || fail "$_w: did not say [$m]: $(cat "$T/out")"; done
  cmp -s "$T/before" "$V" || fail "$_w: changed the pin file: $(cat "$V")"
  clean "$_w"
}
mv "$D/$ZIPN" "$T/gone"
good; current "$ZIPN" "$H" "$C"
checked "--check on current pins" 0 "are TAG Ghidra_9.9_build's"
good; current "$ZIPN" "$H" "$O"
checked "--check, a stale DIGEST" 3 "DIGEST is $O, but tag Ghidra_9.9_build peels to $C"
good; current old.zip "$Z" "$C"
checked "--check, a stale ZIP and ZIP_SHA256" 3 "ZIP is old.zip, but" "ZIP_SHA256 is $Z, but release Ghidra_9.9_build's body says $H"
good; ref tag "$O"; printf '{"object":{"type":"commit","sha":"%s"}}\n' "$C" > "$A/git/tags/$O"; current "$ZIPN" "$H" "$O"
checked "--check, an annotated tag peeled" 3 "peels to $C"
good; release "$(body "$H")" "$ZIPN" extra.zip; current "$ZIPN" "$H" "$C"
checked "--check, two .zip assets" 1 "2 .zip assets"
run --check --check; [ "$rc" = 2 ] || fail "--check twice: exit $rc, not 2"
mv "$T/gone" "$D/$ZIPN"

echo "-- the token goes to api.github.com alone, and not on a command line"
cat > "$T/bin/curl" <<STUB
#!/bin/sh
printf '%s\n' "\$*" >> "$T/curl.args"
case " \$* " in *" -K - "*) cat >> "$T/curl.stdin" ;; esac
exit 22
STUB
chmod +x "$T/bin/curl"
good; : > "$T/curl.args"; : > "$T/curl.stdin"
rc=0
PATH="$T/bin:$PATH" TMPDIR="$T/tmp" SHIPYARD_SCRIPTS="$T/shipyard" SHIPYARD_FETCH_TRIES=1 GH_TOKEN=sekrit \
  sh "$R/scripts/pin-ghidra.sh" > "$T/out" 2>&1 || rc=$?
[ "$rc" = 1 ] || fail "a failing curl: exit $rc: $(cat "$T/out")"
grep -q 'https://api.github.com/repos/NationalSecurityAgency/ghidra/releases/tags/Ghidra_9.9_build' "$T/curl.args" \
  || fail "did not ask GitHub's release API: $(cat "$T/curl.args")"
grep -q 'Authorization: Bearer sekrit' "$T/curl.stdin" || fail "did not authenticate to api.github.com"
if grep -q sekrit "$T/curl.args"; then fail "the token is on curl's command line"; fi
good; : > "$T/curl.args"; : > "$T/curl.stdin"
rc=0
PATH="$T/bin:$PATH" TMPDIR="$T/tmp" SHIPYARD_SCRIPTS="$T/shipyard" SHIPYARD_FETCH_TRIES=1 GH_TOKEN=sekrit \
  GHIDRA_API_URL=https://elsewhere.example sh "$R/scripts/pin-ghidra.sh" > "$T/out" 2>&1 || rc=$?
[ -s "$T/curl.args" ] || fail "the other host was not asked"
if grep -q sekrit "$T/curl.args" "$T/curl.stdin"; then fail "the token went to another host"; fi
echo "pin-ghidra-test: PASS"
