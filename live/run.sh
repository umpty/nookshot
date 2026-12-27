#!/usr/bin/env bash
set -euo pipefail

# Installs a disk image on a worker of GitHub, gives it the permission a person would give, and uses it.
if [ "${GITHUB_ACTIONS:-}" != true ]; then
  echo "live tests change permissions and take over the screen, so they only run on a worker of GitHub" >&2
  exit 2
fi

image=$1
out=$2
id=io.github.umpty.nookshot
permissions="/Library/Application Support/com.apple.TCC/TCC.db"
approvals="$HOME/Library/Group Containers/group.com.apple.replayd/ScreenCaptureApprovals.plist"
mkdir -p "$out"
sw_vers

mount=$(mktemp -d)
hdiutil attach -quiet -nobrowse -mountpoint "$mount" "$image"
cp -R "$mount/nookshot.app" /Applications/
hdiutil detach -quiet "$mount"
codesign --verify --strict /Applications/nookshot.app
lipo -archs /Applications/nookshot.app/Contents/MacOS/nookshot
du -sh /Applications/nookshot.app

shortcuts='{"area":{"character":"e","keyCode":14,"modifiers":8},"window":{"character":"5","keyCode":23,"modifiers":9},"screen":{"character":"3","keyCode":20,"modifiers":9},"repeatArea":{"character":"2","keyCode":19,"modifiers":9}}'
defaults write "$id" shortcuts -data "$(printf %s "$shortcuts" | xxd -p | tr -d '\n')"

# Without the permission it has to say so instead of taking anything.
open /Applications/nookshot.app
sleep 5
screencapture -x "$out/first-start.png"
pkill -x nookshot
sleep 1

requirement=$(codesign -d -r- /Applications/nookshot.app 2> /dev/null | sed -n 's/^.*designated => //p')
csreq -r="$requirement" -b "$out/requirement"
sudo sqlite3 "$permissions" "insert or replace into access (service, client, client_type, auth_value, auth_reason, auth_version, csreq, indirect_object_identifier, flags) values ('kTCCServiceScreenCapture', '$id', 0, 2, 4, 1, X'$(xxd -p "$out/requirement" | tr -d '\n')', 'UNUSED', 0)"
rm "$out/requirement"
sudo killall tccd || true
sleep 1

# The compiler of an older system may refuse what a newer one takes, so one build serves all of them.
if [ -f dist/driver ]; then
  install -m 755 dist/driver "$RUNNER_TEMP/driver"
else
  live/build.sh "$RUNNER_TEMP/driver"
fi

# The first picture makes the system ask once more, over everything else. A person clicks Allow.
open /Applications/nookshot.app
sleep 3
swift -e 'import CoreGraphics
import Foundation
for (code, down) in [(20, true), (20, false)] {
  let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: down)
  event?.flags = [.maskControl, .maskCommand]
  event?.post(tap: .cghidEventTap)
  usleep(50_000)
}'
sleep 4
screencapture -x "$out/system-question.png"
pkill -x nookshot
pkill -x UserNotificationCenter || true
plutil -p "$approvals" || true
/usr/libexec/PlistBuddy -c "Print" "$approvals" | head -40 || true
killall replayd || true
python3 -I - "$approvals" "$id" <<'PYTHON'
import datetime
import plistlib
import sys

path, name = sys.argv[1:]
with open(path, "rb") as file:
    data = plistlib.load(file)
later = datetime.datetime(3024, 1, 1)
for key, value in data.items():
    if name in key and isinstance(value, dict):
        for field in value:
            if isinstance(value[field], datetime.datetime):
                value[field] = later
with open(path, "wb") as file:
    plistlib.dump(data, file)
PYTHON
killall replayd cfprefsd || true
sleep 1

# A tidy desktop, whatever was open before.
osascript -e 'tell application "Finder" to close every window' \
  -e 'tell application "System Events" to set visible of (every process whose visible is true and name is not "Finder") to false' || true

open /Applications/nookshot.app
sleep 4
status=0
"$RUNNER_TEMP/driver" "$out" | tee "$out/result.txt" || status=$?

process=$(pgrep -x nookshot)
before=$(ps -o time= -p "$process")
sleep 20
echo "processor time before and after 20 idle seconds: $before $(ps -o time= -p "$process")"
echo "memory: $(footprint "$process" 2> /dev/null | grep -m 1 Footprint || ps -o rss= -p "$process")"
lsof -nP -a -i -p "$process" && { echo "it opened a network connection" >&2; status=1; }
exit "$status"
