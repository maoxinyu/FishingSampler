#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../FishingSampler"
app="$PWD/dist/鱼漂声音采样.app"
base="$app/Contents"
mode=${1:-run}
case "$mode" in
  --package) ;;
  run|--verify) pkill -x FishingSampler || true ;;
  *) echo "Usage: $0 [--verify|--package]" >&2; exit 2 ;;
esac
mkdir -p "$base/MacOS"
if [[ "$mode" == "--package" ]]; then
  xcrun swiftc -target arm64-apple-macos13.0 -swift-version 5 -O -parse-as-library     Sources/FishingSampler/*.swift -o "$base/MacOS/FishingSampler"
else
  swift build --build-system native -c release
  cp "$(swift build --build-system native -c release --show-bin-path)/FishingSampler" "$base/MacOS/"
fi
cat > "$base/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleExecutable</key><string>FishingSampler</string>
<key>CFBundleIdentifier</key><string>local.forever.FishingSampler</string>
<key>CFBundleName</key><string>鱼漂声音采样</string>
<key>CFBundleShortVersionString</key><string>1.0.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSAudioCaptureUsageDescription</key><string>采集系统播放的游戏声音并保存鱼漂样本</string>
</dict></plist>
PLIST
if [[ "$mode" == "--package" ]]; then
  codesign --force --sign - "$app"
  codesign --verify --strict "$app"
  ditto -c -k --keepParent "$app" dist/FishingSampler-macOS-arm64.zip
  exit 0
fi
../script/sign_local.sh "$app"
open "$app"
if [[ "${1:-}" == "--verify" ]]; then
  sleep 1
  pgrep -x FishingSampler
fi
