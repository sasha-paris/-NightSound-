#!/usr/bin/env bash
# Compile with the installed Xcode SDK. No Apple account or signing secret needed.
set -euo pipefail
cd "$(dirname "$0")/.."

kind="${1:-}"
case "$kind" in
  simulator) sdk=iphonesimulator; destination="generic/platform=iOS Simulator" ;;
  device) sdk=iphoneos; destination="generic/platform=iOS" ;;
  *) echo "Usage: $0 simulator|device" >&2; exit 64 ;;
esac

mkdir -p ci-output/logs .build/results
rm -rf ".build/results/${kind}.xcresult"

xcodebuild \
  -project NightSound.xcodeproj \
  -scheme NightSound \
  -configuration Debug \
  -sdk "$sdk" \
  -destination "$destination" \
  -derivedDataPath "$PWD/.build/$kind" \
  -resultBundlePath "$PWD/.build/results/$kind.xcresult" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build 2>&1 | tee "ci-output/logs/$kind.log"

expected=".build/$kind/Build/Products/Debug-$sdk/NightSound.app"
test -d "$expected"
test -f "$expected/NightSound"
echo "Verified compiled product: $expected"
