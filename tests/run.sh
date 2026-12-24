#!/bin/bash
# macOS: static + Simulator tests. Linux/WSL: static checks + Theos build + package checks.
set -e -o pipefail
cd "$(dirname "$0")/.."
python3 tests/static_checks.py
if [ "$(uname)" = Darwin ]; then
  mkdir -p build
  "$THEOS/vendor/logos/bin/logos.pl" -c generator=internal Tweak.x > build/Tweak.m
  xcrun --sdk iphonesimulator clang -target arm64-apple-ios15.0-simulator -fobjc-arc \
    -I. -Ibuild -include objc/runtime.h -include objc/message.h tests/harness.m \
    -framework UIKit -framework Foundation -framework CoreGraphics -framework MediaPlayer -framework AVFoundation -o build/harness
  ID=$(xcrun simctl list devices available -j | python3 -c 'import json,sys;print([d["udid"] for v in json.load(sys.stdin)["devices"].values() for d in v if d["name"].startswith("iPhone")][-1])')
  xcrun simctl boot "$ID" || true
  xcrun simctl bootstatus "$ID" -b
  xcrun simctl spawn "$ID" "$PWD/build/harness"
else
  echo "SKIP behaviour tests (they need the iOS Simulator; run the Tests workflow)"
  make clean package FINALPACKAGE=1
  deb=$(ls -t packages/*.deb | head -1)
  dpkg-deb -c "$deb"
  test "$(dpkg-deb -f "$deb" Architecture)" = iphoneos-arm64 && echo "PASS package architecture"
fi
