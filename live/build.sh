#!/usr/bin/env bash
set -euo pipefail

# Builds the program that uses nookshot in the live tests, for every system it runs on.
swiftc -swift-version 5 -suppress-warnings -target "$(uname -m)-apple-macos15.0" live/main.swift live/recording.swift -o "$1"
