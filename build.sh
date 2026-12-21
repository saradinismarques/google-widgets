#!/bin/zsh
# Builds and installs "Google Widgets.app" without Xcode (Command Line Tools only).
set -euo pipefail
cd "$(dirname "$0")"

SDK=$(xcrun --show-sdk-path)
TARGET="$(uname -m)-apple-macos14.0"
BUILD=build
APP="$BUILD/Google Widgets.app"
EXT="$APP/Contents/PlugIns/GCalWidgetExtension.appex"

# Small incrementing build number (macOS mis-reads very large ones for widget extensions).
BUILD_NUMBER=$(( $(cat .build-number 2>/dev/null || echo 1) + 1 ))
echo "$BUILD_NUMBER" > .build-number
rm -rf "$BUILD"
mkdir -p "$APP/Contents/MacOS" "$EXT/Contents/MacOS"

fill() { # fill <src plist> <dest> <bundle id> <exe> <name>
  sed -e "s/\$(DEVELOPMENT_LANGUAGE)/en/" \
      -e "s/\$(PRODUCT_BUNDLE_IDENTIFIER)/$3/" \
      -e "s/\$(EXECUTABLE_NAME)/$4/" \
      -e "s/\$(PRODUCT_NAME)/$5/" "$1" > "$2"
  plutil -insert LSMinimumSystemVersion -string 14.0 "$2"
  # The app gets a new build number every build so macOS re-reads the widget list.
  # The widget extension keeps version 1: chronod rejects it if its version and the
  # LaunchServices record disagree ("bundleStubNotSupported" -> blank widget).
  if [ "$3" = "com.saramarques.GCalWidget" ]; then
    plutil -replace CFBundleVersion -string "$BUILD_NUMBER" "$2"
  fi
  plutil -insert CFBundleSupportedPlatforms -json '["MacOSX"]' "$2"
  plutil -insert DTPlatformName -string macosx "$2"
  plutil -insert DTSDKName -string "macosx$(xcrun --show-sdk-version)" "$2"
  plutil -insert DTPlatformVersion -string "$(xcrun --show-sdk-version)" "$2"
}

echo "Compiling widget extension..."
swiftc -O -sdk "$SDK" -target "$TARGET" -application-extension -parse-as-library \
  -Xlinker -application_extension -Xlinker -e -Xlinker _NSExtensionMain \
  -module-name GCalWidgetExtension \
  Shared/*.swift Widget/*.swift -o "$EXT/Contents/MacOS/GCalWidgetExtension"
fill Widget/Info.plist "$EXT/Contents/Info.plist" com.saramarques.GCalWidget.Widget GCalWidgetExtension GCalWidgetExtension
# Reminders scheduled by the widget show the widget bundle's icon, so it needs one too.
mkdir -p "$EXT/Contents/Resources"
cp App/AppIcon.icns "$EXT/Contents/Resources/AppIcon.icns"
plutil -insert CFBundleIconFile -string AppIcon "$EXT/Contents/Info.plist"

echo "Compiling app..."
swiftc -O -sdk "$SDK" -target "$TARGET" -parse-as-library -module-name GCalWidget \
  Shared/*.swift App/*.swift -o "$APP/Contents/MacOS/Google Widgets"
fill App/Info.plist "$APP/Contents/Info.plist" com.saramarques.GCalWidget "Google Widgets" "Google Widgets"
mkdir -p "$APP/Contents/Resources"
cp App/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
plutil -insert CFBundleIconFile -string AppIcon "$APP/Contents/Info.plist"

echo "Signing (ad-hoc)..."
codesign --force --sign - --options runtime --entitlements Widget/Widget.entitlements "$EXT"
codesign --force --sign - --options runtime --entitlements App/App.entitlements "$APP"
codesign --verify --deep --strict "$APP"

echo "Installing to /Applications..."
pkill -x "Google Widgets" 2>/dev/null || true
pkill -x "Calendar Widget" 2>/dev/null || true
rm -rf "/Applications/Google Widgets.app" "/Applications/Calendar Widget.app"   # old name
cp -R "$APP" /Applications/
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/Google Widgets.app"
pluginkit -a "/Applications/Google Widgets.app/Contents/PlugIns/GCalWidgetExtension.appex" || true
echo "Done."
