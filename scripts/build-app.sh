#!/usr/bin/env bash
# Builds dori-dock.app from source: the app, the dori-dock CLI inside it, ad-hoc signed.
# Usage: scripts/build-app.sh [output-dir]   (default: <repo>/build; prints the absolute .app path)
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
out_dir="${1:-$repo_root/build}"
mkdir -p "$out_dir"
out_dir="$(cd "$out_dir" && pwd)"
app="$out_dir/dori-dock.app"
cd "$repo_root"

command -v go >/dev/null || { echo "Go is required to build dori-dock-phone" >&2; exit 1; }
build() { /usr/bin/lockf -k /tmp/dori-dock-build.lock swift build -c release "$@"; }
build --product DoriDockApp
build --product dori-dock
bin_dir="$(build --show-bin-path)"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/bin"
cp "$bin_dir/DoriDockApp" "$app/Contents/MacOS/DoriDockApp"
cp "$bin_dir/dori-dock" "$app/Contents/Resources/bin/dori-dock"

version="$("$bin_dir/dori-dock" --version)"
receiver="$app/Contents/Resources/bin/dori-dock-phone"
(
    cd phone/daemon
    CGO_ENABLED=0 go build -trimpath -buildvcs=false -ldflags "-X main.version=$version" \
        -o "$receiver" ./cmd/dori-dock-phone
)
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>dori-dock</string>
  <key>CFBundleDisplayName</key><string>dori-dock</string>
  <key>CFBundleIdentifier</key><string>io.github.sleepycroc.dori-dock</string>
  <key>CFBundleExecutable</key><string>DoriDockApp</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$version</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppTransportSecurity</key>
  <dict>
    <key>NSAllowsLocalNetworking</key><true/>
  </dict>
  <key>NSMicrophoneUsageDescription</key><string>dori-dock listens after you press the hotkey so you can talk to your Dori.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>dori-dock turns what you say into text before you send it to your Dori.</string>
</dict>
</plist>
PLIST

codesign --force --sign - "$app/Contents/Resources/bin/dori-dock"
codesign --force --sign - "$receiver"
codesign --force --sign - "$app"
echo "$app"
