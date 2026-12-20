#!/bin/sh
set -eu
cd "$(dirname "$0")"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
"${SWIFTC:-swiftc}" -module-cache-path "$tmp/modules" Sources/BenchTurnFence.swift Sources/Graphite.swift Sources/Link.swift Tests/main.swift -o "$tmp/GraphiteChecks"
"$tmp/GraphiteChecks" "$@"
