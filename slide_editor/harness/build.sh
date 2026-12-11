#!/bin/bash
# harness.app (Catalyst) を build/harness/ に作る。使い方は run.sh。
set -euo pipefail
cd "$(dirname "$0")"
SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX26.0.sdk
A=../build/harness/harness.app; mkdir -p $A/Contents/MacOS
swiftc -parse-as-library -target arm64-apple-ios17.0-macabi -sdk $SDK -F $SDK/System/iOSSupport/System/Library/Frameworks \
  -module-name harness -o $A/Contents/MacOS/harness main.swift
cat > $A/Contents/Info.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleExecutable</key><string>harness</string><key>CFBundleIdentifier</key><string>local.bmse.harness</string>
<key>CFBundleName</key><string>harness</string><key>CFBundlePackageType</key><string>APPL</string><key>LSMinimumSystemVersion</key><string>14.0</string>
<key>UIDeviceFamily</key><array><integer>2</integer></array></dict></plist>
P
codesign -f -s - $A
echo built $A
