#!/usr/bin/env bash
set -euo pipefail

# The live test program is built again exactly when its sources changed. A made compiler counts how often.
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/live" "$work/bin"
cp "$root/live/build.sh" "$root/live/main.swift" "$root/live/recording.swift" "$work/live/"
cat > "$work/bin/swiftc" << 'END'
#!/usr/bin/env bash
echo built >> "$COUNT"
while [ "$1" != -o ]; do shift; done
echo program > "$2"
END
chmod +x "$work/bin/swiftc"
export COUNT="$work/count" PATH="$work/bin:$PATH"
expect() {
  "$work/live/build.sh" "$work/driver"
  test -x "$work/driver"
  if [ "$(wc -l < "$COUNT" | tr -d ' ')" != "$1" ]; then
    echo "live/build.sh: $2" >&2
    exit 1
  fi
}
expect 1 "it was not built"
expect 1 "it was built again without a change"
# The time of a file says nothing after a download, so only its content counts.
touch "$work/live/main.swift"
expect 1 "it was built again because of a time"
echo "// changed" >> "$work/live/recording.swift"
expect 2 "an old build was used for new sources"
rm "$work/dist/driver.sources"
expect 3 "a build of unknown sources was used"
