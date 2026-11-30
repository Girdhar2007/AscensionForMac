#!/bin/zsh
# Builds Ascension.app into ./build. Pass --install to copy it to /Applications and launch it.
set -e
cd "${0:a:h}/.."
swift build -c release
APP=build/Ascension.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Ascension "$APP/Contents/MacOS/Ascension"
# The read-only MCP server ships inside the app so Claude can be pointed at a stable path.
cp .build/release/ascension-mcp "$APP/Contents/MacOS/ascension-mcp"
cp Support/Info.plist "$APP/Contents/Info.plist"
cp Support/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# The desktop widget: a sandboxed extension that reads the snapshot the app writes.
WIDGET="$APP/Contents/PlugIns/AscensionWidget.appex"
mkdir -p "$WIDGET/Contents/MacOS"
cp .build/release/AscensionWidget "$WIDGET/Contents/MacOS/AscensionWidget"
cp Support/Widget-Info.plist "$WIDGET/Contents/Info.plist"
# Ad-hoc signature: enough for a personal, unsandboxed tool run on this Mac.
codesign --force --sign - --timestamp=none "$APP/Contents/MacOS/ascension-mcp"
codesign --force --sign - --timestamp=none --entitlements Support/Widget.entitlements "$WIDGET"
codesign --force --sign - --timestamp=none "$APP"
echo "Built $APP"
if [[ "$1" == "--install" ]]; then
    pkill -x Ascension || true
    rm -rf /Applications/Ascension.app
    cp -R "$APP" /Applications/
    open /Applications/Ascension.app
    echo "Installed and launched /Applications/Ascension.app"
fi
