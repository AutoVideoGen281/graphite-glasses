#!/bin/sh
# Tests the iPhone's ChatGPT code on the Mac, without OpenAI and without a phone.
set -eu
cd "$(dirname "$0")"
port=${1:-18455}; out=$(mktemp -d)
xcrun swiftc -swift-version 5 ../ios/ChatGPT/*.swift ../ios/Telegram/Account.swift ../ios/Telegram/Tools.swift ../ios/Attachments.swift ../ios/Models.swift ../ios/Smooth.swift ../ios/Parakeet.swift ../ios/Parts.swift main.swift -o "$out/checks"
python3 fake_openai.py "$port" & server=$!
trap 'kill $server; rm -rf "$out"' EXIT
until curl -s -o /dev/null "http://127.0.0.1:$port/log"; do sleep 0.1; done
"$out/checks" "http://127.0.0.1:$port"
