#!/bin/zsh
# Builds a clean, shareable "Ascension MVP" (Apple silicon) and zips it to the Desktop.
# It has its own bundle ID and data folder, so it never reads or touches your own Ascension data.
set -e
cd "${0:a:h}/.."
swift build -c release
OUT=build/mvp
APP="$OUT/Ascension MVP.app"
rm -rf "$OUT"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Ascension "$APP/Contents/MacOS/Ascension"
cp .build/release/ascension-mcp "$APP/Contents/MacOS/ascension-mcp"
cp Support/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Support/Info.plist "$APP/Contents/Info.plist"
PL="$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.ascension.mvp" "$PL"
/usr/libexec/PlistBuddy -c "Set :CFBundleName Ascension MVP" "$PL"
/usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName Ascension MVP" "$PL"
/usr/libexec/PlistBuddy -c "Add :AscensionDataFolder string Ascension MVP" "$PL"
/usr/libexec/PlistBuddy -c "Add :LSArchitecturePriority array" -c "Add :LSArchitecturePriority:0 string arm64" "$PL"
# The widget reads the MVP's own data folder, never yours.
WIDGET="$APP/Contents/PlugIns/AscensionWidget.appex"
mkdir -p "$WIDGET/Contents/MacOS"
cp .build/release/AscensionWidget "$WIDGET/Contents/MacOS/AscensionWidget"
cp Support/Widget-Info.plist "$WIDGET/Contents/Info.plist"
WPL="$WIDGET/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.ascension.mvp.widget" "$WPL"
/usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName Ascension MVP" "$WPL"
/usr/libexec/PlistBuddy -c "Add :AscensionDataFolder string Ascension MVP" "$WPL"
ENT="$OUT/Widget.entitlements"
sed 's|Application Support/Ascension/Widget/|Application Support/Ascension MVP/Widget/|' Support/Widget.entitlements > "$ENT"
xattr -cr "$APP"   # no Finder metadata in the zip
codesign --force --sign - --timestamp=none "$APP/Contents/MacOS/ascension-mcp"
codesign --force --sign - --timestamp=none --entitlements "$ENT" "$WIDGET"
rm "$ENT"
codesign --force --sign - --timestamp=none "$APP"
cat > "$OUT/READ ME FIRST.txt" <<'TXT'
Ascension MVP: a menu bar focus timer with goals, a journal and insights.

Needs: a Mac with Apple silicon (M1 or later) on macOS 26 Tahoe or newer.

Install
1. Unzip, then drag "Ascension MVP" into your Applications folder.
2. Open it. macOS will say it can't check the app, because it isn't from the App Store.
   Go to System Settings > Privacy & Security, scroll down and click "Open Anyway", then open it again.
3. It lives in the menu bar (the mountain icon). Click it to start a focus session.
   Settings > General > "Show in Dock" if you'd like it in the Dock too.

Widget: right-click the desktop > Edit Widgets, search "Ascension MVP" and drag it out.

Shortcuts: Control-Option-S start/pause, Control-Option-N quick note, Control-Option-I log an interruption.

Everything stays on your Mac: no account, no tracking, nothing sent anywhere.
TXT
ZIP="$HOME/Desktop/Ascension MVP.zip"
rm -f "$ZIP"
(cd "$OUT" && ditto -c -k --norsrc --keepParent "Ascension MVP.app" "$ZIP.tmp.zip" && \
  zip -q "$ZIP.tmp.zip" "READ ME FIRST.txt" && mv "$ZIP.tmp.zip" "$ZIP")
echo "Built $APP"
echo "Zipped to $ZIP"
