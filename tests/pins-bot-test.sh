#!/bin/sh
# platform: host-agnostic
# usage: sh tests/pins-bot-test.sh
#   scripts/pins-bot.sh, with pin-ghidra.sh stubbed (tests/pin-ghidra-test.sh covers it): `moved` says yes
#   exactly when a pin line moved since the branch left main, and 2, never 1, when git cannot tell;
#   `values` hands on the filled pins and refuses one of the wrong shape; `apply` writes those lines and
#   nothing else; `fill` prints the values only when pin-ghidra.sh changed something, and nothing when it
#   fails. And .github/workflows/pins-bot.yml: run on a push to renovate/** alone, no write token in the
#   job that reads upstream, no upstream bytes in the job that holds one.
# spec: scripts/pins-bot.sh
set -eu
REPO="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "pins-bot-test: FAIL: $*" >&2; exit 1; }
# platform: OS X 10.9's /usr/bin/git is a Command Line Tools stub, there whether or not they are installed.
git --version >/dev/null 2>&1 || { echo "no git that runs -- skipping"; exit 77; }
T="$(mktemp -d "${TMPDIR:-/tmp}/pins-bot.XXXXXX")"
trap 'rm -rf "$T"' EXIT
R="$T/repo"; mkdir -p "$R/scripts" "$R/components/ghidra"
V="$R/components/ghidra/version"
cp "$REPO/scripts/pins-bot.sh" "$REPO/scripts/pin-shape.sh" "$R/scripts/"; cp "$REPO/components/ghidra/version" "$V"
git -C "$R" init -q; git -C "$R" config user.email t@t; git -C "$R" config user.name t
git -C "$R" add -A; git -C "$R" commit -qm main; git -C "$R" branch -m main
bot() { ( cd "$R" && sh scripts/pins-bot.sh "$@" ); }
edit() { sed "s|^$1=.*|$1=$2|" "$V" > "$T/p" && cat "$T/p" > "$V"; }
Z=0000000000000000000000000000000000000000000000000000000000000000
C=1111111111111111111111111111111111111111

echo "-- moved"
git -C "$R" checkout -q -b renovate/other; edit REPO https://example.invalid; git -C "$R" commit -qam other
if bot moved main > "$T/out"; then fail "a change to no pin counted: $(cat "$T/out")"; fi
git -C "$R" checkout -q main; edit SRC_SHA256 "$Z"; git -C "$R" commit -qam later
git -C "$R" checkout -q -b renovate/ghidra HEAD~1; edit TAG Ghidra_99.1_build; git -C "$R" commit -qam tag
bot moved main > "$T/out" || fail "a moved TAG was not seen"
[ "$(grep -c '^[-+]TAG=' "$T/out")" = 2 ] && [ "$(wc -l < "$T/out" | tr -d ' ')" = 2 ] || fail "moved printed: $(cat "$T/out")"
for k in ZIP ZIP_SHA256 DIGEST SRC_SHA256; do
  git -C "$R" checkout -q -b "renovate/$k" main~1; edit $k x; git -C "$R" commit -qam "$k"
  bot moved main > "$T/out" || fail "a moved $k was not seen"
done
git -C "$R" checkout -q renovate/ghidra
rc=0; bot moved nosuchref > "$T/out" 2> "$T/err" || rc=$?
[ "$rc" = 2 ] && [ ! -s "$T/out" ] || fail "moved, no merge base: exit $rc"

echo "-- values and apply"
want="ZIP=$(sed -n 's/^ZIP=//p' "$V") ZIP_SHA256=$(sed -n 's/^ZIP_SHA256=//p' "$V") DIGEST=$(sed -n 's/^DIGEST=//p' "$V") SRC_SHA256=$(sed -n 's/^SRC_SHA256=//p' "$V")"
[ "$(bot values)" = "$want" ] || fail "values: $(bot values), not $want"
for b in "ZIP x.tar" "ZIP a;b.zip" "ZIP_SHA256 abc" "DIGEST $Z" "SRC_SHA256 $C"; do
  edit ${b%% *} "${b#* }"
  if bot values > /dev/null 2> "$T/err"; then fail "handed on $b"; fi
  grep -q "${b%% *} is '" "$T/err" || fail "values, $b: $(cat "$T/err")"
  git -C "$R" checkout -q -- components
done
cp "$V" "$T/before"
for bad in "TAG=Ghidra_99.2_build" "REPO=x" "DIGEST=$Z" "ZIP_SHA256=$C" "ZIP=../x.zip" "ZIP=\$(touch$T/pwned).zip" \
  "DIGEST=$C DIGEST=$C" "DIGEST=$C SRC_SHA256=abc"; do
  # shellcheck disable=SC2086
  if bot apply $bad > /dev/null 2>&1; then fail "applied [$bad]"; fi
  cmp -s "$T/before" "$V" || fail "a refused [$bad] wrote the pin file"
done
[ "$(bot apply ZIP=new.zip ZIP_SHA256=$Z DIGEST=$C SRC_SHA256=$Z)" = changed ] || fail "apply did not say changed"
[ "$(diff "$T/before" "$V" | grep -c '^>')" = 4 ] && grep -qx ZIP=new.zip "$V" && grep -qx "DIGEST=$C" "$V" || fail "apply wrote: $(diff "$T/before" "$V")"
[ "$(bot apply ZIP=new.zip)" = unchanged ] || fail "a second apply changed the pin file"
git -C "$R" checkout -q -- components

echo "-- fill"
cat > "$R/scripts/pin-ghidra.sh" <<'STUB'
#!/bin/sh
echo run >> "$STUB_LOG"
[ "$STUB_RC" = 0 ] || exit "$STUB_RC"
[ -z "$STUB_ZIP" ] || { p="$(dirname "$0")/../components/ghidra/version"; sed "s|^ZIP=.*|ZIP=$STUB_ZIP|" "$p" > "$p.new" && mv "$p.new" "$p"; }
STUB
fill() {  # fill <base-ref> <pin-ghidra status> <ZIP it writes, or empty>
  : > "$T/calls"
  ( cd "$R" && env STUB_LOG="$T/calls" STUB_RC="$2" STUB_ZIP="$3" sh scripts/pins-bot.sh fill "$1" ) > "$T/out" 2> "$T/err"
}
fill main 0 moved.zip || fail "fill: exit $? ($(cat "$T/err"))"
[ "$(cat "$T/out")" = "$(bot values)" ] && grep -q '^ZIP=moved.zip ' "$T/out" || fail "fill handed on [$(cat "$T/out")]"
git -C "$R" checkout -q -- components
fill main 0 "" || fail "fill, current pins: exit $?"
[ ! -s "$T/out" ] && [ -s "$T/calls" ] || fail "fill, current pins: handed on [$(cat "$T/out")]"
if fill main 1 ""; then fail "fill, a failed pin-ghidra.sh: exit 0"; fi
[ ! -s "$T/out" ] && grep -q 'pin-ghidra.sh could not write' "$T/err" || fail "fill, a failed pin-ghidra.sh: [$(cat "$T/out")] $(cat "$T/err")"
if fill nosuchref 0 x.zip; then fail "fill, no merge base: exit 0"; fi
[ ! -s "$T/out" ] && [ ! -s "$T/calls" ] || fail "fill, no merge base ran pin-ghidra.sh"
git -C "$R" checkout -q renovate/other
fill main 0 x.zip || fail "fill, no pin moved: exit $?"
[ ! -s "$T/out" ] && [ ! -s "$T/calls" ] || fail "fill, no pin moved ran pin-ghidra.sh"

echo "-- the workflow"
W="$REPO/.github/workflows/pins-bot.yml"
invariants() {  # invariants <workflow>: prints the first one it breaks, and fails
  _on="$(awk '/^on:/ { on = 1; next } on && /^[^ #]/ { exit } on && !/^ *(#.*)?$/ { print }' "$1")"
  [ "$_on" = "  push:
    branches: ['renovate/**']" ] || { echo "on: is not a push to renovate/** alone"; return 1; }
  _run="$(awk 'function ind(l) { match(l, /^ */); return RLENGTH }
    r && (/^ *$/ || ind($0) > ri) { if (index($0, "${{")) print NR ": " $0; next }
    { r = 0 }
    /^ *(- )?run:/ { ri = ind($0); r = 1; if (index($0, "${{")) print NR ": " $0 }' "$1")"
  [ -z "$_run" ] || { echo "a run: block holds \${{ }}: $_run"; return 1; }
  grep -qx 'permissions: {}' "$1" || { echo "a default permission is granted"; return 1; }
  awk '/^  pins:$/ { j = "pins" } /^  push:$/ && seen { j = "push" } /^jobs:$/ { seen = 1 } j { print j ": " $0 }' "$1" > "$T/jobs"
  [ "$(grep -A1 '^pins:     permissions:$' "$T/jobs" | tail -1)" = 'pins:       contents: read' ] \
    && [ "$(grep -A1 '^push:     permissions:$' "$T/jobs" | tail -1)" = 'push:       contents: read' ] \
    && ! grep -Eq '^(pins|push):       [a-z-]+: write' "$T/jobs" || { echo "a job's GITHUB_TOKEN is not read-only"; return 1; }
  if grep '^pins:' "$T/jobs" | grep -Eq 'git push|create-github-app-token|PINS_BOT'; then echo "the pins job can write"; return 1; fi
  grep -q '^pins:           persist-credentials: false' "$T/jobs" || { echo "the pins job's checkout persists its credentials"; return 1; }
  if grep '^push:' "$T/jobs" | grep -q 'github\.token'; then echo "the push job touches upstream's bytes: it reads with github.token"; return 1; fi
  # spec: .github/workflows/pins-bot.yml's header -- an allowlist, not a denylist: any action, with:/env:
  #       input or shell line the push job gains (wget, gh release download, git fetch, ...) fails until it is added below
  awk 'function ind(l) { match(l, /^ */); return RLENGTH }
    /^jobs:$/ { seen = 1; next } seen && /^  [a-z-]+:$/ { j = $1; r = 0; next } j != "push:" { next }
    r && (/^ *$/ || ind($0) > ri) { if ($0 !~ /^ *$/) { sub(/^ */, ""); print } next }
    { r = 0 }
    w && (/^ *$/ || ind($0) > wi) { if ($0 !~ /^ *(#.*)?$/) { sub(/^ */, ""); print b ": " $0 } next }
    { w = 0 }
    /^ *(- )?(with|env): *$/ { wi = ind($0); w = 1; b = $0; sub(/^ *(- )?/, "", b); sub(/: *$/, "", b); next }
    /^ *(- )?(with|env): *[^ ]/ { sub(/^ *(- )?/, ""); print; next }
    /^ *(- )?run: *[|>]?-? *$/ { ri = ind($0); r = 1; next }
    /^ *(- )?(run|uses):/ { sub(/^ *(- )?/, ""); print }' "$1" > "$T/push-lines"
  : > "$T/push-not"
  while IFS= read -r l; do
    case "$l" in
      "uses: actions/create-github-app-token@"*|"uses: actions/checkout@"*) ;;
      *) grep -Fqx -- "$l" "$T/push-allowed" || printf '%s\n' "$l" >> "$T/push-not" ;;
    esac
  done < "$T/push-lines"
  _not="$(cat "$T/push-not")"
  [ -z "$_not" ] || { echo "the push job touches upstream's bytes, or might: not on its allowlist: $_not"; return 1; }
  grep -qx 'push:     needs: pins' "$T/jobs" || { echo "the push job does not need the pins job"; return 1; }
  # spec: .github/workflows/pins-bot.yml's header -- any other key (a step's shell:, the job's container: or
  #       defaults:) could run code beside the App token, so the job's and its steps' keys are listed too
  _keys="$(awk '/^jobs:$/ { seen = 1; next } seen && /^  [a-z-]+:$/ { j = $1; next } j != "push:" { next }
    /^    [^ #-][^:]*:/ { k = $1; sub(/:.*/, "", k); print "job " k }
    /^      - [^ #][^:]*:/ { k = $2; sub(/:.*/, "", k); print "step " k }
    /^        [^ #-][^:]*:/ { k = $1; sub(/:.*/, "", k); print "step " k }' "$1" | sort -u | tr '\n' ' ')"
  [ "$_keys" = "job if job needs job permissions job runs-on job steps step env step id step name step run step uses step with " ] \
    || { echo "the push job has a key not on its allowlist: $_keys"; return 1; }
}
cat > "$T/push-allowed" <<'ALLOWED'
with: client-id: ${{ vars.PINS_BOT_CLIENT_ID }}
with: private-key: ${{ secrets.PINS_BOT_PRIVATE_KEY }}
with: permission-contents: write
with: token: ${{ steps.app.outputs.token }}
env: PINS: ${{ needs.pins.outputs.pins }}
env: BRANCH: ${{ github.ref_name }}
set -eu
# shellcheck disable=SC2086  # spec: scripts/pins-bot.sh apply -- up to four KEY=VALUE words; it refuses any other shape
applied="$(sh scripts/pins-bot.sh apply $PINS)"
[ "$applied" = changed ] || { echo "the pin file already holds them"; exit 0; }
git -c user.name='mavergreen-pins-bot[bot]' -c user.email='342268518+mavergreen-pins-bot[bot]@users.noreply.github.com' \
commit -q -m 'chore(pins): the zip, commit and source SHA-256 of the moved Ghidra tag' \
-m 'Written by .github/workflows/pins-bot.yml: its pins job took ZIP and ZIP_SHA256 from the release, checked the downloaded zip hashes to it, peeled the tag to DIGEST, and checked, with git, that the source tarball is that commit'"'"'s tree.' \
components/ghidra/version
git push origin "HEAD:refs/heads/$BRANCH"
ALLOWED
invariants "$W" > "$T/inv" || fail "pins-bot.yml: $(cat "$T/inv")"
mutant() {  # mutant <what> <message> <sed script>
  sed "$3" "$W" > "$T/mutant.yml"
  if cmp -s "$W" "$T/mutant.yml"; then fail "mutant '$1' changed nothing"; fi
  if invariants "$T/mutant.yml" > "$T/inv"; then fail "invariants passed a workflow with $1"; fi
  grep -qF "$2" "$T/inv" || fail "invariants, $1: said [$(cat "$T/inv")]"
}
mutant "another branch" "on: is not a push" "s|'renovate/\*\*'|'**'|"
mutant "\${{ }} in a run: block" 'a run: block holds' 's/^          set -eu$/          echo "${{ github.head_ref }}"/'
mutant "a writing GITHUB_TOKEN" "not read-only" 's/^      contents: read$/      contents: write/'
mutant "persisted credentials" "persists its credentials" 's/persist-credentials: false/persist-credentials: true/'
mutant "a push job that needs nothing" "does not need the pins job" '/^    needs: pins$/d'
mutant "a default permission" "a default permission is granted" 's/^permissions: {}$/permissions: write-all/'
# spec: .github/workflows/pins-bot.yml's header -- the job that reads upstream holds nothing that writes, and the job that writes reads nothing upstream
mutant "a pins job that pushes" "the pins job can write" 's|^          echo "pins=$pins" >> "$GITHUB_OUTPUT"$|          git push origin HEAD|'
mutant "a pins job with the App's key" "the pins job can write" 's|^          GH_TOKEN: ${{ github.token }}.*|          GH_TOKEN: ${{ secrets.PINS_BOT_PRIVATE_KEY }}|'
mutant "a push job that runs pin-ghidra.sh" "the push job touches upstream" 's|^          git push origin "HEAD:refs/heads/$BRANCH"$|          sh scripts/pin-ghidra.sh \&\& git push origin "HEAD:refs/heads/$BRANCH"|'
mutant "a push job that fetches" "the push job touches upstream" 's|^          applied=.*|          curl -fsSL https://example.invalid/x > x|'
mutant "a push job that wgets" "not on its allowlist: wget" 's|^          set -eu$|          wget https://example.invalid/x|'
mutant "a push job that fetches upstream with git" "not on its allowlist: git fetch" 's|^          git push origin "HEAD:refs/heads/$BRANCH"$|          git fetch https://github.com/NationalSecurityAgency/ghidra \&\& git push origin "HEAD:refs/heads/$BRANCH"|'
mutant "a push job step that downloads upstream" "not on its allowlist: run: gh api" 's|^      - uses: actions/checkout@v7$|      - run: gh api repos/NationalSecurityAgency/ghidra/zipball > x\
      - uses: actions/checkout@v7|'
mutant "a push job checking out upstream" "not on its allowlist: with: repository: NationalSecurityAgency/ghidra" 's|^          token: ${{ steps.app.outputs.token }}$|&\
          repository: NationalSecurityAgency/ghidra|'
mutant "a push job checking out another ref" "not on its allowlist: with: ref: main" 's|^          token: ${{ steps.app.outputs.token }}$|&\
          ref: main|'
mutant "a push job with another token" 'not on its allowlist: with: token: ${{ secrets.SOME_PAT }}' 's|^          token: ${{ steps.app.outputs.token }}$|          token: ${{ secrets.SOME_PAT }}|'
mutant "an App token with more permissions" "not on its allowlist: with: permission-workflows: write" 's|^          permission-contents: write$|&\
          permission-workflows: write|'
mutant "a push job with another env" "not on its allowlist: env: GH_TOKEN" 's|^          BRANCH: ${{ github.ref_name }}$|&\
          GH_TOKEN: ${{ steps.app.outputs.token }}|'
mutant "a push step with a shell:" "a key not on its allowlist" 's|^          BRANCH: ${{ github.ref_name }}$|&\
        shell: python3 {0}|'
mutant "a push job in a container" "a key not on its allowlist" 's|^    needs: pins$|&\
    container: example.invalid/image|'
mutant "a push job with defaults" "a key not on its allowlist" 's|^    needs: pins$|&\
    defaults: { run: { shell: "python3 {0}" } }|'
mutant "a push job with another action" "not on its allowlist: uses: Mavergreen/shipyard" 's|^      - uses: actions/checkout@v7$|      - uses: Mavergreen/shipyard/.github/actions/install@v1\
      - uses: actions/checkout@v7|'
grep -qx '          pins="$(sh scripts/pins-bot.sh fill origin/main)"' "$W" || fail "the pins job does not decide by pins-bot.sh fill"
grep -qx '          applied="$(sh scripts/pins-bot.sh apply $PINS)"' "$W" || fail "the push job does not see apply's status"
grep -qx '          permission-contents: write' "$W" && [ "$(grep -c '^ *permission-' "$W")" = 1 ] || fail "the App token is not contents: write alone"
grep -qx '            components/ghidra/version' "$W" || fail "the push job does not commit the pin file"
grep -qF "user.email='342268518+mavergreen-pins-bot[bot]@users.noreply.github.com'" "$W" || fail "the bot's commit email is not the App's"
echo "pins-bot-test: PASS"
