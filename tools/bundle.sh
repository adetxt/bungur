#!/bin/sh
# Builds Bungur.app for one kind of Mac.
#
# Usage: tools/bundle.sh          build/Bungur.app, for Apple chips
#        tools/bundle.sh --intel  build/intel/Bungur.app, for Intel Macs; may run at the same time as the other
set -eu
cd "$(dirname "$0")/.."
version=$(sed -n 's/^ *version: "\(.*\)"/\1/p' package.blood | head -1)
case ${1:-} in
    "") out=build arch=arm64 ;;
    --intel) out=build/intel arch=x86_64 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
esac
app=$out/Bungur.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
# The Swift part takes a while, so both compilers run at once.
tools/shortcuts.sh "$app" $arch &
swift=$!
# Optimized for size: 43% smaller, and text still shows within about a tenth of the fastest build's time.
blood build bungur.main --opt z --lto full --target $arch-apple-darwin -o $out/bungur
cp $out/bungur "$app/Contents/MacOS/bungur"
cp assets/themes.txt assets/THEMES-LICENSE.txt assets/icon.png native/Bungur.sdef "$app/Contents/Resources/"
cp -R assets/quota "$app/Contents/Resources/quota"
cp -R assets/fonts "$app/Contents/Resources/fonts"

icons=$out/Bungur.iconset
rm -rf "$icons"
mkdir -p "$icons"
for n in 16 32 128 256 512; do
    sips -z $n $n assets/icon.png --out "$icons/icon_${n}x${n}.png" >/dev/null
    sips -z $((n * 2)) $((n * 2)) assets/icon.png --out "$icons/icon_${n}x${n}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/Bungur.icns"

# One "here" line of Finder's Services menu.
service() {
    cat <<PLIST
<dict>
<key>NSMenuItem</key><dict><key>default</key><string>New Bungur $1 Here</string></dict>
<key>NSMessage</key><string>open$1</string>
<key>NSPortName</key><string>Bungur</string>
<key>NSRequiredContext</key><dict><key>NSTextContent</key><string>FilePath</string></dict>
<key>NSSendTypes</key><array><string>NSFilenamesPboardType</string><string>public.plain-text</string></array>
</dict>
PLIST
}

# One kind of file Finder may open with Bungur: name, role, rank, then its type or extensions.
kind() {
    echo "<dict><key>CFBundleTypeName</key><string>$1</string><key>CFBundleTypeRole</key><string>$2</string><key>LSHandlerRank</key><string>$3</string>"
    key=$4
    shift 4
    echo "<key>$key</key><array>"
    for x in "$@"; do echo "<string>$x</string>"; done
    echo "</array></dict>"
}

commit=$(git rev-parse --short HEAD 2>/dev/null || echo "")
build_date=$(date -u +%Y-%m-%d)
printf 'commit=%s\ndate=%s\n' "$commit" "$build_date" > "$app/Contents/Resources/build-info"
why="A program running within Bungur would like to use"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Bungur</string>
<key>CFBundleDisplayName</key><string>Bungur</string>
<key>CFBundleIdentifier</key><string>com.adetxt.bungur</string>
<key>CFBundleExecutable</key><string>bungur</string>
<key>CFBundleIconFile</key><string>Bungur</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$version</string>
<key>BungurCommit</key><string>$commit</string>
<key>BungurBuildDate</key><string>$build_date</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppleScriptEnabled</key><true/>
<key>OSAScriptingDefinition</key><string>Bungur.sdef</string>
<key>MDItemKeywords</key><string>Terminal</string>
<key>CFBundleDocumentTypes</key><array>
$(kind "Terminal scripts" Editor Default CFBundleTypeExtensions command tool sh zsh csh pl)
$(kind Folders Editor Alternate LSItemContentTypes public.directory)
$(kind "Unix programs" Shell Default LSItemContentTypes public.unix-executable)
</array>
<key>NSServices</key><array>
$(service Tab)
$(service Window)
</array>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSAppleEventsUsageDescription</key><string>$why AppleScript.</string>
<key>NSBluetoothAlwaysUsageDescription</key><string>$why Bluetooth.</string>
<key>NSCalendarsUsageDescription</key><string>$why your calendar.</string>
<key>NSCameraUsageDescription</key><string>$why the camera.</string>
<key>NSContactsUsageDescription</key><string>$why your contacts.</string>
<key>NSLocalNetworkUsageDescription</key><string>$why the local network.</string>
<key>NSLocationUsageDescription</key><string>$why your location.</string>
<key>NSMicrophoneUsageDescription</key><string>$why the microphone.</string>
<key>NSPhotoLibraryUsageDescription</key><string>$why your photos.</string>
<key>NSRemindersUsageDescription</key><string>$why your reminders.</string>
<key>NSSpeechRecognitionUsageDescription</key><string>$why speech recognition.</string>
<key>NSMotionUsageDescription</key><string>$why motion data.</string>
<key>NSSystemAdministrationUsageDescription</key><string>A program running within Bungur requires elevated privileges.</string>
</dict></plist>
PLIST
plutil -lint "$app/Contents/Info.plist"
wait $swift
if [ -d "$app/Contents/Frameworks" ]; then codesign --force --sign - "$app"/Contents/Frameworks/*.dylib; fi
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "built $app $version"
