#!/bin/bash
set -euo pipefail
which xcodegen >/dev/null || { echo "brew install xcodegen"; exit 1; }
# Modelo CoreML del cabezal (requiere una vez: python3 -m pip install coremltools numpy)
python3 tools/make_head.py
xcodegen generate
xcodebuild -project AimSense.xcodeproj -scheme AimSense \
  -configuration Release -archivePath build/AimSense.xcarchive archive
xcodebuild -exportArchive -archivePath build/AimSense.xcarchive \
  -exportPath build/ipa -exportOptionsPlist Export.plist
echo "IPA sin firmar en build/ipa"
