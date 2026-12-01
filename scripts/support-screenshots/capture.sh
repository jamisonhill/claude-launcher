#!/bin/zsh
# capture.sh — take the raw support screenshots from a Debug build running
# against the made-up library from make-demo.py. Captures only that copy's
# own windows (grab.py), never the desktop or other apps.
#
#   ./capture.sh <raw-output-dir>
#
# Never reads or writes ~/Library/Application Support/ClaudeLauncher: the demo
# library lives in a temp folder (OWL_DEMO_DIR / OWL_DEMO_HOME). Needs
# Accessibility and Screen Recording permission for the terminal running it.
#
# Safety: every click and key press first checks that the demo copy is the
# frontmost app, and the script stops if it can't make it so. An earlier
# version typed into whatever was in front, and its Escape presses cancelled
# the Claude Code session in the terminal.

set -u
OUT="${1:?usage: capture.sh <raw-output-dir>}"
HERE="${0:A:h}"
ROOT="${HERE:h:h}"
# Resolved (/private/var/…), so the demo home matches the project paths the
# app reads back; otherwise paths fail to shorten to "~" in the shots.
WORK="$(cd "$(mktemp -d)" && pwd -P)"
mkdir -p "$OUT"

# Window geometry in points. Every click below is relative to this origin.
WX=120; WY=60; WW=1180; WH=820
BUNDLE_ID="com.jamisonhill.claudelauncher.screenshots"

echo "==> Building"
(cd "$ROOT" && swift build >/dev/null) || { echo "build failed"; exit 1; }
BIN_DIR="$(cd "$ROOT" && swift build --show-bin-path)"
UI="$WORK/ui"
swiftc -O "$HERE/ui.swift" -o "$UI" 2>/dev/null || { echo "could not build ui helper"; exit 1; }

# A real .app around the Debug binary. An unbundled process can't be brought
# to the front reliably, which is what let key presses go astray.
APP="$WORK/OWL Screenshots.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/ClaudeLauncher" "$APP/Contents/MacOS/ClaudeLauncher"
for B in "$BIN_DIR"/*.bundle; do [ -e "$B" ] && cp -R "$B" "$APP/Contents/Resources/"; done
mkdir -p "$APP/Contents/Frameworks"
for F in "$BIN_DIR"/*.framework; do [ -e "$F" ] && ditto "$F" "$APP/Contents/Frameworks/$(basename "$F")"; done
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>ClaudeLauncher</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>OWL — AI Launcher</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
codesign --force --sign - "$APP" 2>/dev/null

PID=""
fail() { echo "STOPPED: $1"; [[ -n "$PID" ]] && kill "$PID" 2>/dev/null; exit 1; }

# Bring the demo copy to the front, or stop. Called before every input.
front() {
  local i
  for i in 1 2 3 4 5; do
    "$UI" front "$PID" && return 0
    osascript -e "tell application \"System Events\" to set frontmost of (first process whose unix id is $PID) to true" >/dev/null 2>&1
    sleep 0.5
  done
  fail "couldn't bring the demo app to the front; no keys were sent anywhere else"
}

start() {   # start <demo-dir> [extra open args…]
  local demo="$1"; shift
  open -n -g --env OWL_DEMO_HOME="$demo/home" --env OWL_DEMO_DIR="$demo/support" "$@" "$APP"
  local i
  for i in {1..20}; do
    PID="$(pgrep -n -f "$APP/Contents/MacOS/ClaudeLauncher")" && break
    sleep 0.3
  done
  [[ -n "$PID" ]] || fail "demo app didn't start"
  sleep 2.5
  front
  osascript -e "tell application \"System Events\" to tell (first process whose unix id is $PID)" \
    -e "set position of window 1 to {$WX, $WY}" -e "set size of window 1 to {$WW, $WH}" \
    -e "end tell" >/dev/null || fail "couldn't place the window"
  sleep 1
}
stop() { kill "$PID" 2>/dev/null; sleep 1.5; PID=""; }
# grab <name>: the image, its origin, and every element's position (for
# annotate.py, so callouts are placed by label rather than by pixel).
grab() {
  python3 "$HERE/grab.py" "$UI" "$PID" "$OUT/$1.png" ${2:-} >/dev/null || return
  "$UI" dump "$PID" > "$OUT/$1.ax.txt"
  echo "   $1"
}

# Points relative to the window's top-left corner.
click() { front; "$UI" click $((WX + $1)) $((WY + $2)) ${3:-}; sleep 0.9; }
# keys <text> [modifiers]   e.g. keys n "command down"
keys() {
  front
  local mods=""; [[ -n "${2:-}" ]] && mods=" using {$2}"
  osascript -e "tell application \"System Events\" to keystroke \"$1\"$mods" >/dev/null; sleep 0.8
}
code() {
  front
  local mods=""; [[ -n "${2:-}" ]] && mods=" using {$2}"
  osascript -e "tell application \"System Events\" to key code $1$mods" >/dev/null; sleep 0.6
}
escape() { code 53; }
# clickon <label> [right] [nth]: click the element with that exact
# accessibility label, found fresh each time so layout changes can't misdirect it.
clickon() {
  front
  local xy; xy=($("$UI" find "$PID" "$1" "${3:-1}")) || fail "nothing labelled \"$1\" on screen"
  "$UI" click "${xy[1]}" "${xy[2]}" ${2:-}; sleep 0.9
}
# Click a menu-bar command through Accessibility rather than its shortcut.
menu() {
  front
  osascript -e "tell application \"System Events\" to tell (first process whose unix id is $PID) to click menu item \"$2\" of menu \"$1\" of menu bar 1" >/dev/null \
    || fail "menu $1 › $2 not found"
  sleep 1.2
}
# Press a button in the frontmost sheet, alert or window by its title.
button() {
  front
  osascript - "$PID" "$1" <<'EOF' >/dev/null
on run argv
  set pid to (item 1 of argv) as integer
  set label to item 2 of argv
  tell application "System Events" to tell (first process whose unix id is pid)
    repeat with w in windows
      try
        click button label of sheet 1 of w
        return
      end try
      try
        click button label of w
        return
      end try
      try
        click (first button of (entire contents of w) whose name is label)
        return
      end try
    end repeat
  end tell
end run
EOF
  sleep 0.8
}

echo "==> First run"
mkdir -p "$WORK/empty/home" "$WORK/empty/support"
start "$WORK/empty"
grab welcome
stop

echo "==> Demo library"
python3 "$HERE/make-demo.py" "$WORK/demo" >/dev/null
start "$WORK/demo"

grab main-top
stop
start "$WORK/demo" --env OWL_DEMO_SCROLL_BOTTOM=1
grab main-bottom
stop
python3 "$HERE/make-demo.py" "$WORK/demo" >/dev/null   # fresh library for the rest
start "$WORK/demo"

clickon "northwind-api" "" 2;   grab blocked      # the one in Client Work
clickon "Harbor Dental";        grab harbor

menu Projects "Rename…";        grab rename;      escape
front; "$UI" showmenu "$PID" "Harbor Dental" || fail "no menu for Harbor Dental"; sleep 1
"$UI" windows "$PID" > "$OUT/windows-row-menu.txt"
grab row-menu; escape
clickon "CLIENT WORK, 4" right
# Down past "Ask Siri" and "Rename…" to "Sort By", then open its submenu.
sleep 0.5; code 125; code 125; code 125; code 124; sleep 0.5
"$UI" windows "$PID" > "$OUT/windows-sort-menu.txt"
grab sort-menu; escape; escape

clickon "Search"; keys api;     grab search
keys a "command down"; code 51; escape

clickon "acme-storefront"
clickon "Gemini CLI";           grab gemini       # Gemini CLI's own options
clickon "Claude Code"

menu File "New Project…"; keys podcast-site; grab new-project; escape
menu File "Choose Projects…"; sleep 2;       grab picker;      escape
menu "OWL — AI Launcher" "Settings…"; sleep 1; grab settings; code 13 "command down"   # ⌘W
menu Help "Send Feedback…";                  grab feedback;    escape
"$UI" windows "$PID" > "$OUT/windows-at-end.txt"   # anything left open shows here

stop
rm -rf "$WORK"
echo "==> Raw screenshots in $OUT"
