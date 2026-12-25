#!/bin/sh
# platform: macOS-only -- it starts the installed app in the Aqua session of Mac OS X 10.9
#   usage: sh tests/smoke-gui-mavericks.sh VERSION
#          Opens Mavericks Ghidra VERSION as Finder does, waits for the front end, checks that the Dock
#          shows its java alone, named Ghidra and given the app's icon, fails on any ERROR or Exception
#          it logged, and quits it. GHIDRA_APP points it at another copy of the app. The
#          user's preferences and java_home.save are set aside for the run and put back after it.
#          Exit 77 off Darwin 13, without an Aqua session, or without VERSION.
set -eu
unset CDPATH
fail() { echo "smoke-gui-mavericks: FAIL: $*" >&2; exit 1; }
skip() { echo "smoke-gui-mavericks: SKIP: $*" >&2; exit 77; }
say() { echo "smoke-gui-mavericks: $*"; }
case "$(uname -s)-$(uname -r)" in Darwin-13.*) ;; *) skip "not Mac OS X 10.9" ;; esac
session="$(launchctl managername)" || fail "launchctl managername failed"
[ "$session" = Aqua ] || skip "the session is $session, not Aqua"
[ $# -gt 0 ] || skip "no VERSION (usage: sh tests/smoke-gui-mavericks.sh VERSION)"
[ $# -eq 1 ] || { echo "usage: sh tests/smoke-gui-mavericks.sh VERSION" >&2; exit 2; }
V=$1

APP="${GHIDRA_APP:-/Applications/Mavericks Ghidra.app}"
JDK=/usr/local/mavergreen/jdk25
# platform: ~/Library/ghidra/ghidra_<upstream>_PUBLIC is where 12.2 on 10.9 wrote preferences and
#           application.log
SETTINGS="$HOME/Library/ghidra/ghidra_${V%-mavericks.*}_PUBLIC"
# spec: Ghidra_12.2_build, Ghidra/Features/Base/src/main/java/ghidra/framework/GhidraApplicationConfiguration.java:
#       USER_AGREEMENT_PROPERTY_NAME, and showUserAgreement() shows no dialog when it is "ACCEPT"
AGREEMENT_KEY=USER_AGREEMENT
AGREEMENT_VALUE=ACCEPT
# spec: Ghidra_12.2_build, Ghidra/Features/Base/src/main/java/ghidra/GhidraRun.java logs this after the
#       front-end tool is visible; a 10.9 run wrote "INFO  (GhidraRun) Ghidra startup complete (34885 ms)"
STARTED='Ghidra startup complete ('

[ -d "$APP" ] || fail "no $APP"
APPREAL="$(cd "$APP" && pwd -P)"
# platform: LaunchServices started the app by its /var path where pwd -P says /private/var, so match
#           the form both contain
MATCH="${APPREAL#/private}"
got="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")" \
  || fail "cannot read $APP's version"
[ "$got" = "$V" ] || fail "$APP is version $got, not $V"

processes() { ps axww -o pid= -o command=; }
running="$(processes | grep -F ' ghidra.GhidraRun' | grep -v grep || true)"
[ -z "$running" ] || fail "a Ghidra is already running, quit it first: $running"
java_pid() {
  processes | grep -F "$MATCH/Contents/Resources/ghidra/" | grep -F ' ghidra.Ghidra ghidra.GhidraRun' \
    | awk 'NR == 1 { print $1 }'
}
launcher_pid() {
  processes | grep -F "$MATCH/Contents/Resources/ghidra/support/launch.sh fg " | grep -F ' ghidra.GhidraRun' | grep -Fv ' ghidra.Ghidra ' \
    | awk 'NR == 1 { print $1 }'
}
alive() { [ -n "$1" ] && kill -0 "$1" 2>/dev/null; }

T="$(mktemp -d "${TMPDIR:-/tmp}/ghidra gui smoke.XXXXXX")"
JPID=; LPID=; saved=
stop_ghidra() {
  [ -n "$JPID" ] || JPID="$(java_pid)"
  [ -n "$LPID" ] || LPID="$(launcher_pid)"
  if alive "$JPID"; then kill "$JPID" 2>/dev/null || true
  elif alive "$LPID"; then kill "$LPID" 2>/dev/null || true
  fi
  n=0
  while alive "$JPID" || alive "$LPID"; do
    n=$((n + 1))
    [ "$n" -le 60 ] || return 1
    sleep 1
  done
}
cleanup() {
  if ! stop_ghidra; then
    echo "smoke-gui-mavericks: Ghidra ignored SIGTERM; killing $JPID $LPID" >&2
    kill -9 $JPID $LPID 2>/dev/null || true
  fi
  if [ -n "$saved" ]; then
    for f in preferences java_home.save; do
      rm -f "$SETTINGS/$f"
      if [ -f "$T/$f" ]; then
        cp -p "$T/$f" "$SETTINGS/$f" || { echo "smoke-gui-mavericks: your $f is left in $T" >&2; return; }
      fi
    done
  fi
  rm -rf "$T"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

mkdir -p "$SETTINGS"
for f in preferences java_home.save; do
  [ ! -f "$SETTINGS/$f" ] || cp -p "$SETTINGS/$f" "$T/$f"
done
saved=1
rm -f "$SETTINGS/java_home.save"
printf '%s=%s\n' "$AGREEMENT_KEY" "$AGREEMENT_VALUE" > "$SETTINGS/preferences"

LOG="$SETTINGS/application.log"
before=0
[ ! -f "$LOG" ] || before="$(wc -c < "$LOG")"
since_launch() {
  [ -f "$LOG" ] || return 0
  # platform: a log smaller than it was has been rolled over, so all of it is new
  if [ "$(wc -c < "$LOG")" -lt "$before" ]; then cat "$LOG"; else tail -c "+$((before + 1))" "$LOG"; fi
}

# platform: 10.9's /usr/bin/env has no -u
if ! ( unset JAVA_HOME JDK_JAVA_OPTIONS; PATH=/usr/bin:/bin; export PATH; exec open -a "$APP" ); then
  # platform: open says only LaunchServices' -10810 when the launcher exits early, and LaunchServices
  #           keeps none of its output (a 10.9 guest whose session AWT called headless, mavericks-vm
  #           before v1.0.132); so the system log's last lines are shown, and the launcher is run
  #           directly, in the environment LaunchServices gives an app, for up to 20 s, to say why
  echo "smoke-gui-mavericks: open -a refused $APP; the system log's last lines:" >&2
  tail -n 25 /var/log/system.log >&2 || true
  echo "smoke-gui-mavericks: the app's launcher, run directly, says:" >&2
  ( cd /; exec env -i HOME="$HOME" USER="$USER" LOGNAME="$USER" TMPDIR="${TMPDIR:-/tmp}" \
      PATH=/usr/bin:/bin:/usr/sbin:/sbin "$APP/Contents/MacOS/launcher" ) < /dev/null > "$T/direct" 2>&1 &
  d=$!; n=0
  while alive "$d" && [ "$n" -lt 20 ]; do sleep 1; n=$((n + 1)); done
  if alive "$d"; then echo "(still running after 20 s; stopping it)" >&2; fi
  cat "$T/direct" >&2
  fail "open -a $APP failed"
fi
n=0
until since_launch | grep -qF "$STARTED"; do
  n=$((n + 1))
  [ -n "$JPID" ] || JPID="$(java_pid)"
  [ -n "$LPID" ] || LPID="$(launcher_pid)"
  [ -z "$JPID" ] || alive "$JPID" || { since_launch | tail -40 >&2; fail "Ghidra's java exited before the front end started"; }
  [ "$n" -lt 180 ] || { since_launch | tail -40 >&2; fail "no '$STARTED' in $LOG within 180 s (java pid: ${JPID:-none})"; }
  sleep 1
done
since_launch | grep -F "$STARTED"
JPID="$(java_pid)"; LPID="$(launcher_pid)"
alive "$JPID" || fail "found no java process of $APPREAL"
sleep 15
alive "$JPID" || { since_launch | tail -40 >&2; fail "Ghidra's java $JPID died within 15 s of the front end starting"; }

if ps eww -o command= -p "${LPID:-$JPID}" | grep -q ' JAVA_HOME='; then fail "the app was started with JAVA_HOME set"; fi
command="$(ps ww -o command= -p "$JPID")" || fail "Ghidra's java $JPID died while the smoke read its command"
java="${command%% *}"
say "JVM: $java (launch.sh found and saved: $(cat "$SETTINGS/java_home.save" 2>/dev/null || echo none))"
"$java" -version > "$T/ran" 2>&1 || fail "$java -version failed"
"$JDK/bin/java" -version > "$T/jdk" 2>&1 || fail "$JDK/bin/java -version failed"
cmp -s "$T/ran" "$T/jdk" || fail "Ghidra runs on $java, not on $JDK: $(cat "$T/ran")"
say "launcher pid ${LPID:-none}, arguments after ghidra.GhidraRun: launcher [$( [ -z "$LPID" ] || ps ww -o command= -p "$LPID" | sed 's/.* ghidra\.GhidraRun//')] java [${command##* ghidra.GhidraRun}]"

# platform: AppleScript's "background only is false" is what has a Dock icon; asking for one property of
#           all of them at once, because indexing them one by one failed (-1719) in a 10.9 run
ids="$(osascript -e 'tell application "System Events" to get unix id of every process whose background only is false' 2>&1)" \
  || fail "System Events did not list the Dock's processes: $ids"
ours="$(printf '%s\n' "$ids" | tr ', ' '\n\n' | grep -x -e "$JPID" -e "${LPID:-0}" | tr '\n' ' ' || true)"
set -- $ours
# spec: .superpowers/specs/2026-12-22-ghidra-design.md -- "one Dock icon, named Ghidra, with the app's
#       icon, not a second generic java icon"
[ $# -eq 1 ] && [ "$1" = "$JPID" ] || fail "the launch has $# Dock processes (pids $ours), not java $JPID alone"
label="$(lsappinfo info -only LSDisplayName "$JPID")" || fail "lsappinfo cannot read java $JPID"
[ "$label" = '"LSDisplayName"="Ghidra"' ] || fail "the Dock names java $JPID $label, not Ghidra"
# spec: build/make-app.sh -- the app's icon is a launch.properties VM argument, ${INSTALL_DIR}/../ghidra.icns,
#       and upstream's launch.sh sets INSTALL_DIR to the directory it is in followed by /..
ps ww -o command= -p "$JPID" | grep -qF -- " -Xdock:icon=$MATCH/Contents/Resources/ghidra/support/../../ghidra.icns " \
  || fail "java $JPID was not given the app's icon with -Xdock:icon: $(ps ww -o command= -p "$JPID")"
# spec: build/make-app.sh -- the icon reaches java on its command line, where the JVMs Ghidra starts do not
#       inherit it, and not through JDK_JAVA_OPTIONS, where they do
if ps eww -o command= -p "$JPID" | grep -q ' JDK_JAVA_OPTIONS='; then
  fail "java $JPID has JDK_JAVA_OPTIONS in its environment, which every JVM Ghidra starts would inherit"
fi
say "Dock: one process, java $JPID, $label, -Xdock:icon from the app, no JDK_JAVA_OPTIONS"

alive "$JPID" || { since_launch | tail -40 >&2; fail "Ghidra's java $JPID died before the smoke stopped it"; }

stop_ghidra || fail "Ghidra did not exit within 60 s of SIGTERM to java $JPID"
since_launch > "$T/log"
if grep -E 'ERROR|Exception' "$T/log" >&2; then fail "$LOG has ERROR or Exception lines since launch"; fi
say "PASS ($V)"
