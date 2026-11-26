#!/bin/sh
# Builds DockPet.app next to this script.
set -e
cd "$(dirname "$0")"
APP=DockPet.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# The Mac pet and the phone app share one random key, so nothing else on the Wi-Fi can read or fake the focus link.
KEY=ios/Shared/PairKey.swift
[ -f "$KEY" ] || echo "let pairKey = \"$(openssl rand -hex 32)\"" > "$KEY"
swiftc -O -swift-version 5 app/main.swift "$KEY" -o "$APP/Contents/MacOS/DockPet"
cp app/Resources/* "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>DockPet</string>
<key>CFBundleIdentifier</key><string>local.dockpet</string>
<key>CFBundleExecutable</key><string>DockPet</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSUIElement</key><true/>
<key>NSAppleEventsUsageDescription</key><string>The pet sends your message to Instinct through Messages.</string>
<key>NSMicrophoneUsageDescription</key><string>The pet listens when you press Option+R so it can send what you say.</string>
<key>NSSpeechRecognitionUsageDescription</key><string>The pet turns what you say into text for your message.</string>
<key>NSLocalNetworkUsageDescription</key><string>The pet tells the DockPet app on your phone when a focus session is running.</string>
<key>NSBonjourServices</key><array><string>_dockpet._tcp</string></array>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
# A real signing identity keeps the Accessibility permission across rebuilds; ad-hoc signing loses it every time.
ID=$(security find-identity -v -p codesigning | awk 'NR==1 && /\)/ {print $2}')
if [ -n "$ID" ] && codesign -s "$ID" --force "$APP" >/dev/null 2>&1; then echo "signed with $ID"
else codesign -s - --force "$APP" >/dev/null 2>&1 || true; echo "signed ad-hoc"; fi
echo built "$APP"
