#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/pin-source-tarball-test.sh
#          scripts/pin-source-tarball.sh against a fixture git repository standing in for Ghidra's and a
#          fake shipyard serving its tarball: it writes SRC_SHA256 and nothing else, --check writes
#          nothing, and a tarball that is not its commit's tree is refused. Exits: 0 current or written,
#          3 stale (--check), 1 any failure, 2 usage.
set -eu
REPO="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "pin-source-tarball-test: FAIL: $*" >&2; exit 1; }
# platform: OS X 10.9's /usr/bin/git is a Command Line Tools stub, there whether or not they are installed.
git --version >/dev/null 2>&1 || { echo "no git that runs -- skipping"; exit 77; }
T="$(mktemp -d "${TMPDIR:-/tmp}/pin-source-tarball.XXXXXX")"
trap 'rm -rf "$T"' EXIT
T="$(CDPATH='' cd -P -- "$T" && pwd -P)"
SHIPYARD_REAL="$(. "$REPO/build/msc.sh" && echo "$SHIPYARD")"
R="$T/repo"; mkdir -p "$R/scripts" "$R/build" "$R/components/ghidra" "$T/shipyard" "$T/tarballs" "$T/tmp" "$T/nogit"
cp "$SHIPYARD_REAL/mavericks_fetch.sh" "$T/shipyard/"
cp "$REPO/scripts/pin-source-tarball.sh" "$R/scripts/"; cp "$REPO/build/msc.sh" "$R/build/"
n=ghidra
g="$T/up/$n"; mkdir -p "$g/sub"
git -C "$g" init -q; git -C "$g" config user.email t@t; git -C "$g" config user.name t
echo "$n" > "$g/sub/file.txt"; printf '#!/bin/sh\n' > "$g/run.sh"; chmod +x "$g/run.sh"; ln -s sub/file.txt "$g/link"
git -C "$g" add -A; git -C "$g" commit -qm "$n"
C="$(git -C "$g" rev-parse HEAD)"
tarball() {  # tarball <command run inside the tree before it is packed>
  rm -rf "$T/fake"; mkdir -p "$T/fake"
  git -C "$g" archive --format=tar --prefix="$n-$C/" HEAD | tar xf - -C "$T/fake"
  ( cd "$T/fake/$n-$C" && eval "$1" ) || fail "fixture: $1"
  ( cd "$T/fake" && tar cf - "$n-$C" | gzip -n > "$T/tarballs/$n-$C.tar.gz" )
}
tarball true
Z=0000000000000000000000000000000000000000000000000000000000000000
V="$R/components/ghidra/version"
printf 'REPO=https://github.com/NationalSecurityAgency/ghidra\nTAG=Ghidra_9.9_build\nDIGEST=%s\nSRC_SHA256=\n' "$C" > "$V"
cat > "$T/shipyard/fetch_pinned_source.sh" <<F
#!/bin/sh
[ "\$1" = --url ] || exit 9
case "\$3" in *[!0-9a-f]*|'') echo "fetch_pinned_source: '\$3' is not a commit (40 hex digits)" >&2; exit 2 ;; esac
echo "file://$T/tarballs/\${2##*/}-\$3.tar.gz"
F
cat > "$T/shipyard/clone_pinned.sh" <<F
#!/bin/sh
git clone -q "$T/up/\${1##*/}" "\$4" && [ "\$(git -C "\$4" rev-parse HEAD)" = "\$3" ]
F
printf '#!/bin/sh\nexit 1\n' > "$T/nogit/git"; chmod +x "$T/nogit/git"
run() {
  rc=0
  TMPDIR="$T/tmp" SHIPYARD_SCRIPTS="$T/shipyard" SHIPYARD_FETCH_TRIES=1 \
    sh "$R/scripts/pin-source-tarball.sh" "$@" > "$T/out" 2>&1 || rc=$?
}
want() { [ "$rc" = "$1" ] || fail "$2: exit $rc, not $1: $(cat "$T/out")"; }
sum() { shasum -a 256 < "$T/tarballs/$n-$C.tar.gz" | cut -c1-64; }
left() { ls -A "$T/tmp"; ls -A "$R/components/ghidra" | grep -vx version || true; }

cp "$V" "$T/before"
run --bogus; want 2 usage
cmp -s "$T/before" "$V" || fail "a usage error wrote the pin file"

run; want 0 "a first run"
grep -qx "SRC_SHA256=$(sum)" "$V" || fail "SRC_SHA256: $(grep SRC "$V")"
[ "$(diff "$T/before" "$V" | grep -c '^[<>]')" = 2 ] || fail "changed more than the one line: $(diff "$T/before" "$V")"
run; want 0 "a second run"
run --check; want 0 "--check on a current pin"

sed "s/^SRC_SHA256=.*/SRC_SHA256=$Z/" "$V" > "$T/stale"; cp "$T/stale" "$V"
run --check; want 3 "--check on a stale pin"
grep -q "SRC_SHA256 is 0000" "$T/out" || fail "did not name the stale pin: $(cat "$T/out")"
cmp -s "$T/stale" "$V" || fail "--check wrote the pin file"

for m in 'echo changed > sub/file.txt' 'mkdir sub/.git && echo x > sub/.git/config' 'mkdir empty' 'mv run.sh RUN.sh'; do
  tarball "$m"
  run; want 1 "a tarball after [$m]"
  grep -q "is not commit $C's tree" "$T/out" || fail "[$m]: $(cat "$T/out")"
  cmp -s "$T/stale" "$V" || fail "[$m]: wrote the pin file"
  [ -z "$(left)" ] || fail "[$m]: left $(left)"
done

tarball true
rc=0
PATH="$T/nogit:$PATH" TMPDIR="$T/tmp" SHIPYARD_SCRIPTS="$T/shipyard" \
  sh "$R/scripts/pin-source-tarball.sh" > "$T/out" 2>&1 || rc=$?
want 0 "without git"
grep -q "not compared" "$T/out" || fail "without git, did not say the tree went unchecked: $(cat "$T/out")"
grep -qx "SRC_SHA256=$(sum)" "$V" || fail "without git, did not write the pin"

cp "$T/stale" "$V"; mv "$T/tarballs/$n-$C.tar.gz" "$T/gone.tar.gz"
run; want 1 "an unfetchable tarball"
grep -q "could not fetch" "$T/out" || fail "the fetch: $(cat "$T/out")"
cmp -s "$T/stale" "$V" || fail "a failed fetch wrote the pin file"
[ -z "$(left)" ] || fail "a failed run left $(left)"
mv "$T/gone.tar.gz" "$T/tarballs/$n-$C.tar.gz"

grep -v '^SRC_SHA256=' "$T/stale" > "$T/bad"; cp "$T/bad" "$V"
run; want 1 "no SRC_SHA256 line"
cmp -s "$T/bad" "$V" || fail "no SRC_SHA256 line: wrote the pin file"

# A shipyard from before these scripts is named as such, not reported as a failed fetch
mkdir "$T/old"; cp "$T/shipyard/mavericks_fetch.sh" "$T/old/"; cp "$T/stale" "$V"
rc=0
TMPDIR="$T/tmp" SHIPYARD_SCRIPTS="$T/old" sh "$R/scripts/pin-source-tarball.sh" > "$T/out" 2>&1 || rc=$?
want 1 "an old shipyard"
grep -q "has no fetch_pinned_source.sh.*install a current shipyard" "$T/out" || fail "old shipyard: $(cat "$T/out")"
cmp -s "$T/stale" "$V" || fail "an old shipyard: wrote the pin file"
echo "pin-source-tarball-test: PASS"
