#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
xcodebuild -project AgentMeter.xcodeproj -scheme AgentMeter \
    -configuration Release -destination 'generic/platform=macOS' \
    -derivedDataPath .build/Release build
app="$PWD/.build/Release/Build/Products/Release/Agent Meter.app"
test -x "$app/Contents/PlugIns/AgentMeterWidget.appex/Contents/MacOS/AgentMeterWidget"
codesign --verify --deep --strict "$app"
printf '\n%s\n' "$app"
