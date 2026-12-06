#!/bin/bash
# Launch the built app three times on a throwaway data folder (no pages, two pages opened, then
# restored and switched). Quit it each time like ⌘Q, just after a settings write or resize. Fails if it dies, hangs,
# exits with an error or leaves a crash report: the only check that sees a CHECK inside Chromium.
# A quit that Chromium's own shutdown watchdog ends (over 10 s, exit status 2) starts the three launches
# again from a new data folder, up to three times: on a loaded Mac, Chromium's shutdown waits on background
# work that macOS starved (a profile database's fsync, the policy file watcher, the GPU process exiting).
#   Tests/smoke-launch.sh [path/to/Cra.app]     (default build/Cra.app)
set -euo pipefail
cd "$(dirname "$0")/.."
APP="${1:-build/Cra.app}"
EXE="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP/Contents/Info.plist")"
TEST_DIR="$(mktemp -d /tmp/cra-smoke.XXXXXX)"
DATA="$TEST_DIR/data"
REPORTS="$HOME/Library/Logs/DiagnosticReports"
mkdir -p "$DATA"
touch "$TEST_DIR/started"
PID=""
cleanup() {
  [ -n "$PID" ] && kill -9 "$PID" 2>/dev/null || true
  rm -rf "$TEST_DIR"
}
trap cleanup EXIT

fail() {
  echo "Smoke: FAIL: $*"
  echo "--- last lines of the app's output"
  tail -40 "$TEST_DIR/run-"*.log "$DATA/cra.log" 2>/dev/null || true
  exit 1
}

# Seeds an off-centre frame on the secondary display when present, or quits like
# ⌘Q: an Apple event to this pid only, never to the installed Cra.
cat > "$TEST_DIR/quit.swift" <<'EOF'
import AppKit
if CommandLine.arguments[1] == "frame" {
    let _ = NSApplication.shared
    let screen = NSScreen.screens.last!.visibleFrame
    let size = NSSize(width: min(1000, max(640, screen.width - 160)),
                      height: min(700, max(420, screen.height - 180)))
    let frame = NSRect(x: screen.minX + floor((screen.width - size.width) / 3),
                       y: screen.minY + floor((screen.height - size.height) / 3),
                       width: size.width, height: size.height)
    let json = try! JSONSerialization.data(withJSONObject: ["windows": [["frame": NSStringFromRect(frame)]]])
    print(String(decoding: json, as: UTF8.self))
    exit(0)
}
let pid = pid_t(CommandLine.arguments[1])!
exit(NSRunningApplication(processIdentifier: pid)?.terminate() == true ? 0 : 1)
EOF
xcrun swiftc "$TEST_DIR/quit.swift" -o "$TEST_DIR/quit"

# A new data folder: past onboarding, no quit warning, and not reading Arc's preferences on this machine.
fresh_data() {
  rm -rf "$DATA"
  mkdir -p "$DATA"
  cat > "$DATA/settings.json" <<'EOF'
{"hasSeenImportPrompt": true, "warnBeforeQuitting": false, "toolbarDefaultMigrated": true, "showToolbar": false}
EOF
  "$TEST_DIR/quit" frame > "$DATA/windows.json"
}
FIRST="file://$TEST_DIR/first.html"
SECOND="file://$TEST_DIR/second.html"
printf '%s\n' '<!doctype html><title>Cra smoke first</title><p>First tab</p>' > "$TEST_DIR/first.html"
printf '%s\n' '<!doctype html><title>Cra smoke second</title><p>Second tab</p>' > "$TEST_DIR/second.html"

check_page() {
  local label="$1" url="$2" title="$3"
  for _ in $(seq 20); do
    printf '%s\n' "cra://debug?selectedTab=$label" "cra://debug?pageEval=$label&js=document.title" >> "$TEST_DIR/commands"
    for _ in $(seq 5); do
      if grep -Fq "selected tab $label: $url" "$DATA/cra.log" &&
         grep -Fq "page eval $label: $title" "$DATA/cra.log"; then
        return
      fi
      kill -0 "$PID" 2>/dev/null || fail "app exited while checking $label"
      sleep 0.2
    done
  done
  fail "the selected tab and its renderer did not agree at $label"
}

check_toolbar() {
  python3 - "$DATA/settings.json" "$1" <<'PY_CHECK' || fail "toolbar state should be $1"
import json, sys
actual = json.load(open(sys.argv[1]))["showToolbar"]
assert actual is (sys.argv[2] == "true"), actual
PY_CHECK
}

run() {
  local n="$1" what="$2"
  cp "$DATA/windows.json" "$TEST_DIR/expected-$n.json"
  CRA_DATA_DIR="$DATA" CRA_COMMAND_FILE="$TEST_DIR/commands" CRA_TEST_BACKGROUND=1 \
    "$APP/Contents/MacOS/$EXE" > "$TEST_DIR/run-$n.log" 2>&1 &
  PID=$!
  # The command file appears once the app has finished launching.
  for _ in $(seq 120); do
    [ -e "$TEST_DIR/commands" ] && break
    kill -0 "$PID" 2>/dev/null || fail "launch $n ($what): the app exited while starting"
    sleep 0.5
  done
  [ -e "$TEST_DIR/commands" ] || fail "launch $n ($what): not ready after 60 s"
  if [ "$n" = 2 ]; then
    check_toolbar true
    echo "cra://open?url=$FIRST" >> "$TEST_DIR/commands"
    check_page opened-first "$FIRST" 'Cra smoke first'
    echo "cra://open?url=$SECOND" >> "$TEST_DIR/commands"
    check_page opened-second "$SECOND" 'Cra smoke second'
  elif [ "$n" = 3 ]; then
    check_toolbar false
    check_page restored-second "$SECOND" 'Cra smoke second'
    echo 'cra://action/nextTab' >> "$TEST_DIR/commands"
    check_page switched-first "$FIRST" 'Cra smoke first'
    echo 'cra://action/previousTab' >> "$TEST_DIR/commands"
    check_page switched-back "$SECOND" 'Cra smoke second'
  fi
  kill -0 "$PID" 2>/dev/null || fail "launch $n ($what): the app died before quitting"
  echo "cra://debug?windows=1" >> "$TEST_DIR/commands"
  for _ in $(seq 50); do
    grep -q 'Cra windows: MainWindowController' "$TEST_DIR/run-$n.log" && break
    sleep 0.1
  done
  python3 - "$TEST_DIR/expected-$n.json" "$TEST_DIR/run-$n.log" <<'PY' || fail "launch $n ($what): the window moved or resized on launch"
import json, re, sys
expected = json.load(open(sys.argv[1]))["windows"][0]["frame"]
match = re.search(r"Cra windows: MainWindowController .*? frame=(.*?) parent=", open(sys.argv[2]).read())
def numbers(frame):
    return [float(n) for n in re.findall(r"-?[0-9]+(?:\.[0-9]+)?", frame)]
assert match, "No browser window"
assert numbers(match[1]) == numbers(expected), (expected, match[1])
PY
  # A settings write just before quitting (#36 crashed on one at quit).
  echo "cra://action/toggleToolbar" >> "$TEST_DIR/commands"
  sleep 0.3
  if [ "$n" = 2 ]; then
    # Both commands run in the same poll, before the 300 ms frame debounce.
    local resized
    resized=$(python3 - "$TEST_DIR/expected-$n.json" <<'PY'
import json, re, sys
value = json.load(open(sys.argv[1]))["windows"][0]["frame"]
x, y, width, height = [float(n) for n in re.findall(r"-?[0-9]+(?:\.[0-9]+)?", value)]
print(f"{max(640, width - 87):g}x{max(420, height - 53):g}")
PY
)
    printf '%s\n' "cra://debug?windowSize=$resized" 'cra://debug?quit=1' >> "$TEST_DIR/commands"
  else
    "$TEST_DIR/quit" "$PID" || fail "launch $n ($what): the app did not take the quit event"
  fi
  for _ in $(seq 60); do
    kill -0 "$PID" 2>/dev/null || break
    sleep 0.5
  done
  kill -0 "$PID" 2>/dev/null && fail "launch $n ($what): still running 30 s after quitting"
  local status=0
  wait "$PID" || status=$?
  PID=""
  rm -f "$TEST_DIR/commands"
  # Chromium's teardown watchdog (shutdown_watchdog_mac.cc): its shutdown ran past 10 s, so it exited with
  # RESULT_CODE_HUNG. Started over below; a quit that hangs every time still fails.
  if [ "$status" = 2 ] && grep -q 'Teardown watchdog expired' "$TEST_DIR/run-$n.log"; then
    echo "Smoke: launch $n ($what): Chromium's shutdown watchdog ended the quit after 10 s ($(uptime | sed 's/.*load/load/'))"
    tail -5 "$TEST_DIR/run-$n.log"
    watchdog="launch $n ($what)"
    return 0
  fi
  [ "$status" = 0 ] || fail "launch $n ($what): exited with status $status"
  if [ "$n" = 2 ]; then check_toolbar false; else check_toolbar true; fi
  if [ "$n" = 2 ]; then
    python3 - "$DATA/windows.json" "$TEST_DIR/expected-$n.json" <<'PY' || fail "the last resize was lost at quit"
import json, re, sys
def frame(path):
    value = json.load(open(path))["windows"][0]["frame"]
    return [float(n) for n in re.findall(r"-?[0-9]+(?:\.[0-9]+)?", value)]
before = frame(sys.argv[2])
width, height = max(640, before[2] - 87), max(420, before[3] - 53)
expected = [before[0], before[1] + before[3] - height, width, height]
assert frame(sys.argv[1]) == expected, (frame(sys.argv[1]), expected)
PY
  fi
  echo "Smoke: launch $n $what and quits cleanly"
}

attempt=1
while :; do
  fresh_data
  watchdog=""
  run 1 "starts with no pages"
  [ -n "$watchdog" ] || run 2 "opens two fixture tabs"
  [ -n "$watchdog" ] || run 3 "restores and switches between both tabs"
  [ -n "$watchdog" ] || break
  [ "$attempt" -lt 3 ] || fail "$watchdog: Chromium's shutdown watchdog ended the quit in all 3 attempts"
  attempt=$((attempt + 1))
  # A burst of load passes first (up to a minute): while every core is busy, those background threads barely run.
  for _ in $(seq 12); do
    sysctl -n vm.loadavg | tr -d '{}' | awk -v cores="$(sysctl -n hw.ncpu)" '{ exit !($1 < cores) }' && break
    sleep 5
  done
  echo "Smoke: starting over from a new data folder (attempt $attempt of 3)"
done
sleep 3  # ReportCrash writes a moment after the process is gone
CRASHES="$(find "$REPORTS" -maxdepth 1 -name "$EXE*.ips" -newer "$TEST_DIR/started" 2>/dev/null || true)"
[ -z "$CRASHES" ] || fail "crash reports were written:"$'\n'"$CRASHES"
echo "Smoke: passed"
