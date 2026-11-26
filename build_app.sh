#!/bin/zsh
# Build and package the macOS app: dist/GitHub Trending Explainer.app
set -e
cd "$(dirname "$0")"
swift build -c release
APP="dist/GitHub Trending Explainer.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/TrendBot "$APP/Contents/MacOS/TrendBot"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>GitHub Trending Explainer</string>
  <key>CFBundleDisplayName</key><string>GitHub Trending Explainer</string>
  <key>CFBundleIdentifier</key><string>local.trendbot</string>
  <key>CFBundleExecutable</key><string>TrendBot</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force -s - "$APP" >/dev/null 2>&1 || true
echo "✅ Built $APP"
