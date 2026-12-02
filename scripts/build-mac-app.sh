#!/usr/bin/env bash
# Builds a runnable, ad-hoc-signed PaperTack.app from the Swift package,
# for development on machines with only Command Line Tools. Release builds
# come from the Xcode project (see README "Xcode project").
#
# Usage: scripts/build-mac-app.sh [debug|release] [--sandbox]
#   --sandbox  sign with Apps/Mac/PaperTack.entitlements (App Sandbox on);
#              the library then lives in the app's container.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/env.sh

CONFIG="debug"
SANDBOX=0
for arg in "$@"; do
    case "$arg" in
        debug|release) CONFIG="$arg" ;;
        --sandbox) SANDBOX=1 ;;
        *) echo "unknown argument: $arg" >&2; exit 64 ;;
    esac
done

swift build --scratch-path "$SCRATCH" -c "$CONFIG" --product PaperTackMac
BIN_DIR="$(swift build --scratch-path "$SCRATCH" -c "$CONFIG" --show-bin-path)"

APP="$DIST/PaperTack.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/PaperTackMac" "$APP/Contents/MacOS/PaperTack"
# Resource bundles go in Contents/Resources; PaperTackUI's ResourceBundle
# looks there first (SwiftPM's default accessor would look at the .app root,
# which breaks code signing).
cp -R "$BIN_DIR/PaperTack_PaperTackUI.bundle" "$APP/Contents/Resources/"
cp -R Apps/Mac/Resources/*.lproj "$APP/Contents/Resources/"
# The Xcode target gets its icon from Apps/Shared/Assets.xcassets, which
# nothing compiles here; this bundle carries the .icns instead. Both come
# out of scripts/make-app-icon.py, so they cannot drift.
cp Apps/Mac/PaperTack.icns "$APP/Contents/Resources/"

# Placeholder identifier: replace via Config/Base.xcconfig for real builds.
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>com.example.papertack.dev</string>
    <key>CFBundleName</key><string>PaperTack</string>
    <key>CFBundleDisplayName</key><string>PaperTack</string>
    <key>CFBundleExecutable</key><string>PaperTack</string>
    <key>CFBundleIconFile</key><string>PaperTack</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleLocalizations</key><array><string>en</string><string>fr</string><string>es</string></array>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSSupportsAutomaticTermination</key><false/>
    <!-- Record Audio in a notebook or document; as in Apps/Mac/Info.plist. -->
    <key>NSMicrophoneUsageDescription</key><string>PaperTack uses the microphone when you choose Record Audio in a notebook or document. Recordings are saved in your library on this device.</string>
    <!-- Import → Wi-Fi Transfer…; as in Apps/Mac/Info.plist (fr/es come from the copied InfoPlist.strings). -->
    <key>NSLocalNetworkUsageDescription</key><string>PaperTack uses the local network for Wi-Fi Transfer, so another device on the same network can add files to your library and download from it while the transfer window is open.</string>
    <!-- Finder's Open With and the Dock icon; as in Apps/Mac/Info.plist. -->
    <key>CFBundleDocumentTypes</key><array><dict>
        <key>CFBundleTypeName</key><string>Documents and files</string>
        <key>CFBundleTypeRole</key><string>Viewer</string>
        <key>LSHandlerRank</key><string>Alternate</string>
        <key>LSItemContentTypes</key><array><string>com.adobe.pdf</string><string>public.image</string><string>public.plain-text</string><string>public.rtf</string><string>org.openxmlformats.wordprocessingml.document</string><string>com.microsoft.word.doc</string><string>org.openxmlformats.spreadsheetml.sheet</string><string>public.zip-archive</string><string>public.data</string></array>
    </dict></array>
</dict>
</plist>
PLIST

# iCloud Drive's file provider can attach Finder info to bundles in this
# folder; codesign rejects bundles carrying such attributes.
xattr -cr "$APP"
if [[ $SANDBOX -eq 1 ]]; then
    codesign --force --sign - --entitlements Apps/Mac/PaperTack.entitlements "$APP"
else
    codesign --force --sign - "$APP"
fi
codesign --verify --strict "$APP"
echo "Built $APP ($CONFIG$([[ $SANDBOX -eq 1 ]] && echo ', sandboxed'))"
