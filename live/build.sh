#!/usr/bin/env bash
set -euo pipefail

# Puts the program that uses nookshot in the live tests at $1. The compiler of an older system may refuse what a newer
# one takes, so one build serves all of them, as long as it was made from these sources.
cd "$(dirname "$0")/.."
sources=(live/main.swift live/recording.swift)
fingerprint=$(cat live/build.sh "${sources[@]}" | shasum -a 256 | cut -d ' ' -f 1)
if [ ! -f dist/driver ] || [ "$(cat dist/driver.sources 2> /dev/null)" != "$fingerprint" ]; then
  mkdir -p dist
  rm -f dist/driver dist/driver.sources
  swiftc -swift-version 5 -suppress-warnings -target "$(uname -m)-apple-macos15.0" "${sources[@]}" -o dist/driver
  echo "$fingerprint" > dist/driver.sources
fi
install -m 755 dist/driver "$1"
