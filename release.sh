#!/bin/bash
# Builds a signed, notarized, distributable OWL-AI-Launcher DMG.
#
#   ./release.sh            build + sign only (no Apple submission)
#   ./release.sh --notarize  also submit to Apple and staple the ticket
#
# Notarization needs credentials stored once in your keychain:
#
#   xcrun notarytool store-credentials claude-launcher \
#     --apple-id "you@example.com" \
#     --team-id HFAWAP3F3Z \
#     --password "app-specific-password-from-appleid.apple.com"
#
# The password is an *app-specific* password, not your Apple ID password.
# Generate one at appleid.apple.com → Sign-In and Security → App-Specific
# Passwords. Nothing here ever sees your real credentials.
set -eu

# PRODUCT_NAME is the SwiftPM target (the compiled binary, never seen).
# APP_NAME is the bundle Finder and the Dock show.
PRODUCT_NAME="ClaudeLauncher"
APP_NAME="OWL — AI Launcher"
DISPLAY_NAME="OWL — AI Launcher"
BUNDLE_ID="com.jamisonhill.claudelauncher"
# Defaults to the latest release tag, so a local build reports the version
# that's actually installed and Sparkle doesn't offer it an "update" to itself.
VERSION="${VERSION:-$(git -C "$(dirname "$0")" describe --tags --abbrev=0 2>/dev/null | sed 's/^v//')}"
VERSION="${VERSION:?no version: pass VERSION=x.y.z}"
TEAM_ID="HFAWAP3F3Z"
SIGN_ID="Developer ID Application: Jamison Hill ($TEAM_ID)"
KEYCHAIN_PROFILE="claude-launcher"

cd "$(dirname "$0")"
DIST="dist"
APP="$DIST/$APP_NAME.app"
DMG="$DIST/OWL-AI-Launcher-$VERSION.dmg"

echo "==> Compiling (release)…"
swift build -c release
BINARY="$(swift build -c release --show-bin-path)/$PRODUCT_NAME"

echo "==> Assembling $APP …"
rm -rf "$APP" "$DMG"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BINARY" "$APP/Contents/MacOS/$PRODUCT_NAME"

# Swift packages with resources (ObedFeedback's feedback form) build a
# *.bundle next to the binary. The app crashes on launch without it, so copy
# every one into Contents/Resources, where Bundle.module looks for it.
for BUNDLE in "$(dirname "$BINARY")"/*.bundle; do
  [ -e "$BUNDLE" ] && cp -R "$BUNDLE" "$APP/Contents/Resources/"
done

# Embedded frameworks (Sparkle, for Check for Updates…) go in
# Contents/Frameworks, where the binary's rpath points. ditto keeps the
# framework's internal symlinks, which a plain cp -R can flatten.
mkdir -p "$APP/Contents/Frameworks"
for FRAMEWORK in "$(dirname "$BINARY")"/*.framework; do
  [ -e "$FRAMEWORK" ] && ditto "$FRAMEWORK" "$APP/Contents/Frameworks/$(basename "$FRAMEWORK")"
done

# Regenerate the icon from source so it can never drift from Icon/make-icon.swift.
if [ -f Icon/make-icon.swift ]; then
  swift Icon/make-icon.swift >/dev/null
  iconutil -c icns Icon/AppIcon.iconset -o Icon/AppIcon.icns
  cp Icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>              <string>$DISPLAY_NAME</string>
    <key>CFBundleDisplayName</key>       <string>$DISPLAY_NAME</string>
    <key>CFBundleExecutable</key>        <string>$PRODUCT_NAME</string>
    <key>CFBundleIconFile</key>          <string>AppIcon</string>
    <key>CFBundleIconName</key>          <string>AppIcon</string>
    <key>CFBundleIdentifier</key>        <string>$BUNDLE_ID</string>
    <key>CFBundlePackageType</key>       <string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key>           <string>$VERSION</string>
    <key>LSMinimumSystemVersion</key>    <string>14.0</string>
    <key>NSHighResolutionCapable</key>   <true/>
    <key>NSPrincipalClass</key>          <string>NSApplication</string>
    <!-- Sparkle: the appcast publish.sh updates, and the public half of the
         Obed Works EdDSA key (private half in the login Keychain). Never
         change the key: installed copies would refuse every update. -->
    <key>SUFeedURL</key>                 <string>https://obedworks.com/ai-launcher/appcast.xml</string>
    <key>SUPublicEDKey</key>             <string>agzJqhGLJUbBkIY4gjF2oVLL9QhuJa8Ody+WYTqVCV8=</string>
    <key>SUEnableAutomaticChecks</key>   <true/>
</dict>
</plist>
PLIST
printf 'APPL????' > "$APP/Contents/PkgInfo"

# Hardened Runtime (--options runtime) and a secure timestamp are both
# prerequisites for notarization; Apple rejects submissions without them.
echo "==> Signing with Developer ID…"
# Inside-out: Sparkle's nested helpers, then the frameworks, then the app.
# --deep would re-sign the helpers without their entitlements; Apple's
# notarization needs our Developer ID on every one of them.
sign() {
  codesign --force --timestamp --options runtime \
           --preserve-metadata=entitlements --sign "$SIGN_ID" "$1"
}
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
if [ -d "$SPARKLE" ]; then
  for XPC in "$SPARKLE/Versions/B/XPCServices/"*.xpc; do sign "$XPC"; done
  sign "$SPARKLE/Versions/B/Autoupdate"
  sign "$SPARKLE/Versions/B/Updater.app"
fi
for FRAMEWORK in "$APP/Contents/Frameworks/"*.framework; do
  [ -e "$FRAMEWORK" ] && sign "$FRAMEWORK"
done
sign "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

echo "==> Building disk image…"
hdiutil create -quiet -volname "$DISPLAY_NAME" -srcfolder "$APP" \
        -ov -format UDZO "$DMG"
codesign --force --timestamp --sign "$SIGN_ID" "$DMG"

if [ "${1:-}" = "--notarize" ]; then
  echo "==> Submitting to Apple for notarization (this takes a few minutes)…"
  xcrun notarytool submit "$DMG" --keychain-profile "$KEYCHAIN_PROFILE" --wait

  echo "==> Stapling the ticket…"
  # Stapling embeds the ticket so Gatekeeper clears the app offline too.
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG"

  echo "==> Verifying as Gatekeeper would see it…"
  spctl --assess --type open --context context:primary-signature -vv "$DMG"
fi

echo
echo "==> Done: $DMG"
