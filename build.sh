#!/bin/zsh
# Builds build/Task Manager.app (universal). Only needs Apple's Command Line Tools.
set -e
cd "${0:A:h}"
VERSION=1.0.0 BUILD=1
APP="Task Manager.app"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
RES="$TMP/$APP/Contents/Resources"
mkdir -p "$TMP/$APP/Contents/MacOS" "$RES" "$TMP/AppIcon.iconset"
JOBS=()
for ARCH in arm64 x86_64; do
  swiftc -O -wmo -swift-version 6 -target "$ARCH-apple-macosx13.0" Sources/*.swift -lIOReport -module-name TaskManager -o "$TMP/$ARCH" &
  JOBS+=($!)
done
for J in $JOBS; do wait $J; done
lipo -create "$TMP/arm64" "$TMP/x86_64" -output "$TMP/$APP/Contents/MacOS/TaskManager"
swift icon.swift "$TMP/AppIcon.iconset"
iconutil -c icns "$TMP/AppIcon.iconset" -o "$RES/AppIcon.icns"
cp -R Resources/*.lproj "$RES/"
# Brazilian systems get the same Portuguese text.
cp -R Resources/pt-PT.lproj "$RES/pt-BR.lproj"
plutil -lint -s "$RES"/*.lproj/*.strings
cat > "$TMP/$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>TaskManager</string>
<key>CFBundleIdentifier</key><string>local.gestordetarefas</string>
<key>CFBundleName</key><string>Task Manager</string>
<key>CFBundleDisplayName</key><string>Task Manager</string>
<key>LSHasLocalizedDisplayName</key><true/>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$BUILD</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
codesign --force --sign - "$TMP/$APP"
mkdir -p build; rm -rf "build/$APP"; mv "$TMP/$APP" build/
echo "OK: $PWD/build/$APP"
