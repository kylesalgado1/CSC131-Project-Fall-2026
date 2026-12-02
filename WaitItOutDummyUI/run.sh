#!/bin/zsh
# Builds the WAIT IT OUT UX prototype and opens it on an iPhone simulator.
# Usage: ./run.sh                    (iPhone 17)
#        ./run.sh "iPhone Air"
#        ./run.sh --demo [device]    stubbed TomTom answers so the screens can be seen without a
#                                    key; the app shows a purple "not real" banner and keeps its
#                                    demo data apart from your own
# TomTom: export TOMTOM_API_KEY, or put the line TOMTOM_API_KEY=... in .env.local (git-ignored).
# The key is handed to the app at launch only; it is not built into the app. A key entered in
# the app's Settings is kept in the Keychain instead and wins over this one.
set -euo pipefail
cd "$(dirname "$0")"
demo=false
if [[ "${1:-}" == "--demo" ]]; then
  demo=true
  shift
fi
device="${1:-iPhone 17}"
bundle_id="com.example.waititout.dummyui"

if [[ -z "${TOMTOM_API_KEY:-}" && -f .env.local ]]; then
  TOMTOM_API_KEY="$(sed -n 's/^TOMTOM_API_KEY=//p' .env.local | head -n 1)"
fi

xcodebuild -project WaitItOutDummy.xcodeproj -scheme WaitItOutDummy \
  -destination "platform=iOS Simulator,name=$device" \
  -derivedDataPath build -quiet build

xcrun simctl boot "$device" 2>/dev/null || true
# Show the simulator window: Simulator.app on older Xcode, DeviceHub on Xcode 27.
open -b com.apple.iphonesimulator 2>/dev/null || open -b com.apple.dt.Devices 2>/dev/null || true
xcrun simctl install "$device" build/Build/Products/Debug-iphonesimulator/WaitItOutDummy.app
xcrun simctl terminate "$device" "$bundle_id" 2>/dev/null || true
if [[ "$demo" == true ]]; then
  echo "Demo mode: stubbed TomTom answers, not real routes or traffic. Tap Load Sample on the Trip tab."
  SIMCTL_CHILD_WAIT_IT_OUT_TOMTOM_STUB=routes SIMCTL_CHILD_WAIT_IT_OUT_STORAGE_FOLDER=Demo \
    xcrun simctl launch "$device" "$bundle_id"
elif [[ -n "${TOMTOM_API_KEY:-}" ]]; then
  SIMCTL_CHILD_TOMTOM_API_KEY="$TOMTOM_API_KEY" xcrun simctl launch "$device" "$bundle_id"
else
  xcrun simctl launch "$device" "$bundle_id"
fi
