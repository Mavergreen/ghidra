#!/bin/sh
# platform: macOS-only -- it starts the installed app in the Aqua session of Mac OS X 10.9
#   usage: sh tests/smoke-gui-mavericks.sh VERSION
#          Checks that Finder shows Mavericks Ghidra VERSION with its own icon, opens it as Finder does,
#          waits for the front end and its window, checks that the Dock shows its java alone, named
#          Ghidra and given the app's icon, fails on any
#          WARN, ERROR or Exception it logged, and quits it. GHIDRA_APP points it at another copy of the
#          app. The user's preferences, java_home.save and ~/Library/ghidra/lastrun are set aside for the
#          run, in ~/Library/ghidra/smoke-gui-mavericks.backup, and put back after it; a run that could not
#          put them back leaves them there, and the next run refuses to start until they are put back.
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
# spec: Ghidra_12.2_build, Ghidra/Features/Base/src/main/java/ghidra/GhidraRun.java writes the install
#       directory to "lastrun" in the settings directory's parent
LASTRUN="$HOME/Library/ghidra/lastrun"
# spec: tests/smoke-gui-mavericks.sh usage -- the backup sits beside the settings, not in $TMPDIR, so
#       that a run killed with SIGKILL or cut short by a reboot leaves it where the next run finds it
BACKUP="$HOME/Library/ghidra/smoke-gui-mavericks.backup"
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
# platform: LaunchServices gives an app whose icon it cannot use the generic application icon, and says
#           nothing (measured on 10.9.5: CFBundleIconFile "ghidra" named Resources/ghidra, the directory,
#           not ghidra.icns), so the icon Finder shows is compared with the generic one
got="$(/usr/bin/python - "$APP" <<'EOT'
import sys
from AppKit import NSWorkspace, NSFileTypeForHFSTypeCode, NSMakeSize
def bits(icon):
    icon.setSize_(NSMakeSize(128, 128))
    return icon.TIFFRepresentation()
w = NSWorkspace.sharedWorkspace()
generic = bits(w.iconForFileType_(NSFileTypeForHFSTypeCode(0x4150504c)))  # 'APPL'
print("generic" if bits(w.iconForFile_(sys.argv[1])).isEqualToData_(generic) else "own")
EOT
)" || fail "cannot read the icon Finder shows for $APP"
[ "$got" = own ] || fail "Finder shows the generic application icon for $APP"
say "Finder: the app has its own icon"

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
tree_of() {  # tree_of <pid>...: those processes and all their descendants, a pid a line
  ps axww -o pid= -o ppid= | awk -v roots="$*" '
    BEGIN { n = split(roots, r, " "); for (i = 1; i <= n; i++) mine[r[i]] = 1 }
    { parent[$1] = $2 }
    END {
      do { more = 0; for (p in parent) if (!(p in mine) && (parent[p] in mine)) { mine[p] = 1; more = 1 } } while (more)
      for (p in mine) if (p in parent) print p
    }'
}

T="$(mktemp -d "${TMPDIR:-/tmp}/ghidra gui smoke.XXXXXX")"
JPID=; LPID=; saved=; backup_made=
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
set_aside() {  # set_aside <function>: calls it with each file the run sets aside
  for p in "$SETTINGS/preferences" "$SETTINGS/java_home.save" "$LASTRUN"; do "$1" "$p" || return 1; done
}
back_up() { [ ! -f "$1" ] || cp -p "$1" "$BACKUP/${1##*/}"; }
put_back() {  # the file as it was before the run, or none where there was none
  rm -f "$1"
  [ ! -f "$BACKUP/${1##*/}" ] || cp -p "$BACKUP/${1##*/}" "$1"
}
cleanup() {
  if ! stop_ghidra; then
    echo "smoke-gui-mavericks: Ghidra ignored SIGTERM; killing $JPID $LPID" >&2
    kill -9 $JPID $LPID 2>/dev/null || true
  fi
  rm -rf "$T"
  if [ -n "$saved" ]; then
    if set_aside put_back; then rm -rf "$BACKUP"
    else echo "smoke-gui-mavericks: what the run set aside is left in $BACKUP" >&2
    fi
  elif [ -n "$backup_made" ]; then
    # spec: tests/smoke-gui-mavericks.sh usage -- nothing was changed yet, so this run's own backup goes
    rm -rf "$BACKUP"
  fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

mkdir -p "$SETTINGS"
[ ! -e "$BACKUP" ] || fail "$BACKUP is left from a run that could not put back the files it holds:" \
  "move them back to $SETTINGS and $LASTRUN (where it holds none, there was none), then remove it"
mkdir "$BACKUP" && backup_made=1 || fail "cannot create $BACKUP"
set_aside back_up || { rm -rf "$BACKUP"; fail "cannot back up the user's files into $BACKUP"; }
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
if ! ( unset JAVA_HOME; PATH=/usr/bin:/bin; export PATH; exec open -a "$APP" ); then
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
# spec: .superpowers/specs/2026-12-22-ghidra-design.md -- "one Dock icon, named Ghidra, with the app's
#       icon, not a second generic java icon": the launch's processes are the launcher and all it started,
#       at any depth, so a java that launch.sh or Ghidra started with a Dock icon of its own counts too
tree_of "$LPID" "$JPID" > "$T/tree"
ours="$(printf '%s\n' "$ids" | tr ', ' '\n\n' | grep -Fx -f "$T/tree" | tr '\n' ' ' || true)"
set -- $ours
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

# platform: stock 10.9's /usr/bin/python 2.7.5 has PyObjC's Quartz (package com.apple.pkg.BSD), whose
#           CGWindowListCopyWindowInfo lists the session's on-screen windows with their owner's pid
#           (measured on 10.9.5 in an Aqua session, from a shell: Finder's and Safari's windows, at layer
#           0, with their sizes and titles, among the session's 20); a window on screen is what "the front
#           end started" means to a user, beyond the log line. That it lists Ghidra's in the CI guest is
#           UNVERIFIED; a list with no window at all means the window server is out of reach, which the
#           smoke tells apart from Ghidra showing none.
windows() {  # windows <pid>: each normal on-screen window of <pid>, "<w>x<h> <title>"; the count on stderr
  /usr/bin/python -c '
import sys, Quartz
pid = int(sys.argv[1])
ws = Quartz.CGWindowListCopyWindowInfo(Quartz.kCGWindowListOptionOnScreenOnly | Quartz.kCGWindowListExcludeDesktopElements, Quartz.kCGNullWindowID)
if not ws:
    sys.stderr.write("CGWindowListCopyWindowInfo gave %s\n" % ("no list" if ws is None else "an empty list"))
    sys.exit(3)
sys.stderr.write("%d on-screen windows in the session\n" % len(ws))
for w in ws:
    b = w.get("kCGWindowBounds") or {}
    if w.get("kCGWindowOwnerPID") == pid and w.get("kCGWindowLayer") == 0 and b.get("Width", 0) > 0 and b.get("Height", 0) > 0:
        print("%dx%d %s" % (b["Width"], b["Height"], (w.get("kCGWindowName") or "").encode("utf-8")))
' "$1"
}
windows "$JPID" > "$T/windows" 2> "$T/windows.err" || fail "the window list could not be read: $(cat "$T/windows.err")"
[ -s "$T/windows" ] || fail "java $JPID shows no window, though it logged '$STARTED' ($(cat "$T/windows.err"))"
say "windows of java $JPID: $(tr '\n' ';' < "$T/windows") ($(cat "$T/windows.err"))"

alive "$JPID" || { since_launch | tail -40 >&2; fail "Ghidra's java $JPID died before the smoke stopped it"; }

stop_ghidra || fail "Ghidra did not exit within 60 s of SIGTERM to java $JPID"
since_launch > "$T/log"
# spec: Ghidra_12.2_build, Ghidra/Framework/Docking/src/main/java/docking/DockingErrorDisplay.java and
#       Ghidra/Framework/Utility/src/main/java/ghidra/util/ConsoleErrorDisplay.java: a warning dialog
#       (Msg.showWarn, such as GhidraRun.java's "Missing Native Components" when there is no decompiler)
#       is logged at WARN as "<title>: <message>", and
#       Generic.jar's log4j-appender-rolling-file.xml lays out application.log's lines as
#       "%d{yyyy-MM-dd HH:mm:ss} %-5p (%c{1}) %m"
# platform: two starts of the 12.2-mavericks.1 front end on 10.9.5 (application.log, 2026-12-23 03:29 and
#           03:30) logged no WARN line. The warnings a first start could reach in GhidraRun.java,
#           DefaultProjectManager.java (default tools) and GhidraToolTemplate.java all name a fault, but whether
#           a first start in the CI guest logs one is UNVERIFIED; any WARN line fails the run until it is
#           matched here as known
if grep -E '^[0-9-]+ [0-9:]+ WARN |ERROR|Exception' "$T/log" > "$T/bad"; then
  echo "smoke-gui-mavericks: the WARN, ERROR and Exception lines in $LOG since launch:" >&2
  cat "$T/bad" >&2
  fail "$LOG has $(wc -l < "$T/bad" | tr -d ' ') WARN, ERROR or Exception lines since launch (above)"
fi
say "PASS ($V)"
