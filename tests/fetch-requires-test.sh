#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/fetch-requires-test.sh
#          scripts/fetch-requires.sh against a stand-in shipyard (pkg_read.sh reading a fixture
#          manifest, the registry, install-products.sh recording its arguments) and a stand-in gh:
#          each requirement goes to install-products.sh at its latest release, in the manifest's
#          order, and every failure stops it before anything is fetched.
set -eu
REPO="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "fetch-requires-test: FAIL: $*" >&2; exit 1; }
T="$(mktemp -d "${TMPDIR:-/tmp}/fetch-requires.XXXXXX")"
trap 'rm -rf "$T"' EXIT
SHIPYARD_REAL="$(. "$REPO/build/msc.sh" && echo "$SHIPYARD")"
S="$T/shipyard"; mkdir -p "$S/lib" "$T/bin" "$T/latest" "$T/tmp"
cp "$SHIPYARD_REAL/lib/vercmp.sh" "$S/lib/"
cat > "$S/pkg_read.sh" <<'STUB'
#!/bin/sh
case "$1" in
  expand) mkdir "$3" && cp "$2" "$3/requires" ;;
  plist)
    n="${3#requires:}"
    [ "${STUB_READ_FAIL:-x}" != "$n" ] || { echo "pkg_read: stevedore could not read the payload" >&2; exit 1; }
    line="$(sed -n "$((n + 1))p" "$2/requires")"
    [ -n "$line" ] || { echo "pkg_read: the manifest ./x/mavergreen.plist in $2 has no scalar requires:$n" >&2; exit 1; }
    [ "$line" != EMPTY ] || line=
    printf '%s\n' "$line" ;;
  *) exit 9 ;;
esac
STUB
cat > "$S/product-name.sh" <<'STUB'
#!/bin/sh
[ "$1" = repo ] || exit 2
case "$2" in jdk25) echo jdk-25 ;; recaulk) echo recaulk ;; *) exit 1 ;; esac
STUB
cat > "$S/install-products.sh" <<STUB
#!/bin/sh
printf '%s\n' "\$*" > "$T/installed"
STUB
cat > "$T/bin/gh" <<STUB
#!/bin/sh
[ "\$1 \$3 \$4" = "api --jq .tag_name" ] || exit 9
r="\${2#repos/Mavergreen/}"; r="\${r%/releases/latest}"
[ -f "$T/latest/\$r" ] || { echo "gh: HTTP 404" >&2; exit 1; }
cat "$T/latest/\$r"
STUB
chmod +x "$T/bin/gh"
echo 25.0.5.1-mavericks.23 > "$T/latest/jdk-25"
echo 20261221.1 > "$T/latest/recaulk"

run() {  # run <manifest requires, one per line>
  printf '%s' "$1" > "$T/pkg"
  rm -f "$T/installed"; rc=0
  PATH="$T/bin:$PATH" TMPDIR="$T/tmp" SHIPYARD_SCRIPTS="$S" sh "$REPO/scripts/fetch-requires.sh" "$T/pkg" "$T/deps" \
    > "$T/out" 2>&1 || rc=$?
}
fetched() {  # fetched <what> <install-products.sh's arguments>
  [ "$rc" = 0 ] || fail "$1: exit $rc: $(cat "$T/out")"
  [ "$(cat "$T/installed")" = "$2" ] || fail "$1: install-products.sh got '$(cat "$T/installed")', not '$2'"
  [ -z "$(ls -A "$T/tmp")" ] || fail "$1: left $(ls -A "$T/tmp") in TMPDIR"
}
refused() {  # refused <what> <text the message holds>
  [ "$rc" = 1 ] || fail "$1: exit $rc, not 1: $(cat "$T/out")"
  grep -qF -- "$2" "$T/out" || fail "$1: did not say [$2]: $(cat "$T/out")"
  [ ! -e "$T/installed" ] || fail "$1: install-products.sh ran: $(cat "$T/installed")"
  [ -z "$(ls -A "$T/tmp")" ] || fail "$1: left $(ls -A "$T/tmp") in TMPDIR"
}

rc=0; sh "$REPO/scripts/fetch-requires.sh" "$T/pkg" > "$T/out" 2>&1 || rc=$?
[ "$rc" = 2 ] || fail "one argument: exit $rc, not 2"

run 'jdk25
'
fetched "one requirement" "--fetch-to $T/deps jdk25@25.0.5.1-mavericks.23"
run 'recaulk
jdk25>=25.0.5.1-mavericks.20
'
fetched "two, the second with a floor it meets" "--fetch-to $T/deps recaulk@20261221.1 jdk25@25.0.5.1-mavericks.23"
run 'jdk25>=25.0.5.1-mavericks.24
'
refused "a floor above the latest release" "below the floor 25.0.5.1-mavericks.24"
run ''
refused "a manifest that requires nothing" "requires nothing"
run 'nosuch
'
refused "a requirement not in the registry" "nosuch is not in shipyard's registry"
rm "$T/latest/recaulk"
run 'recaulk
'
refused "no latest release" "Mavergreen/recaulk's latest release"
echo 20261221.1 > "$T/latest/recaulk"
run 'EMPTY
'
refused "an empty entry" "empty requires:0"
export STUB_READ_FAIL=1
run 'jdk25
recaulk
'
refused "a read error after the first entry" "could not read requires:1"
grep -qF "stevedore could not read the payload" "$T/out" || fail "a read error: pkg_read.sh's own message was hidden: $(cat "$T/out")"
unset STUB_READ_FAIL
rm -f "$T/pkg" "$T/installed"; rc=0
PATH="$T/bin:$PATH" TMPDIR="$T/tmp" SHIPYARD_SCRIPTS="$S" sh "$REPO/scripts/fetch-requires.sh" "$T/pkg" "$T/deps" \
  > "$T/out" 2>&1 || rc=$?
refused "no pkg" "no pkg"
echo "fetch-requires-test: PASS"
