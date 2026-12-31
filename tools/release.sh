#!/bin/sh
# Makes the disk image people download, from build/Bungur.app. Prints its path.
#
# Usage: tools/release.sh            an image for this Mac, signed as the bundle is
#        tools/release.sh --notarize  signed with a Developer ID and notarized by Apple
#
# SIGN_IDENTITY   codesign identity (default: the only "Developer ID Application" certificate)
# NOTARY_PROFILE  notarytool keychain profile (default: bungur-notary)
# KEYCHAIN        keychain that holds both (default: the ones macOS looks in)
set -eu
cd "$(dirname "$0")/.."
app=build/Bungur.app
[ -d "$app" ] || { echo "there is no $app: run tools/bundle.sh first" >&2; exit 1; }
identity=${SIGN_IDENTITY:-Developer ID Application}
profile=${NOTARY_PROFILE:-bungur-notary}
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")
dmg=dist/Bungur-$version.dmg
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mode=${1:-}
# Used without quotes, so the path may not hold spaces.
keychain=
[ -z "${KEYCHAIN:-}" ] || keychain="--keychain $KEYCHAIN"

sign() { codesign --force --timestamp --options runtime --sign "$identity" $keychain "$@" >&2; }

# Sends a file to Apple's notary service; anything but acceptance ends with its log.
notarize() {
    result=$(xcrun notarytool submit "$1" --wait --output-format json --keychain-profile "$profile" $keychain)
    id=$(printf %s "$result" | plutil -extract id raw -)
    status=$(printf %s "$result" | plutil -extract status raw -)
    echo "notarization $id: $status" >&2
    if [ "$status" != Accepted ]; then
        xcrun notarytool log "$id" --keychain-profile "$profile" $keychain >&2 || true
        exit 1
    fi
}

if [ "$mode" = --notarize ]; then
    for lib in "$app"/Contents/Frameworks/*.dylib; do [ -e "$lib" ] && sign "$lib"; done
    sign --entitlements packaging/macos/Bungur.entitlements "$app"
    codesign --verify --deep --strict "$app" >&2
    ditto -c -k --keepParent "$app" "$work/app.zip"
    notarize "$work/app.zip"
    xcrun stapler staple "$app" >&2
fi

mkdir -p dist "$work/image"
ditto "$app" "$work/image/Bungur.app"
ln -s /Applications "$work/image/Applications"
rm -f "$dmg"
hdiutil create -quiet -volname Bungur -srcfolder "$work/image" -fs HFS+ -format UDZO "$dmg"

if [ "$mode" = --notarize ]; then
    sign "$dmg"
    notarize "$dmg"
    xcrun stapler staple "$dmg" >&2
    spctl --assess --type execute "$app" >&2
    # What Homebrew needs to install this version.
    cat > dist/bungur.rb <<CASK
cask "bungur" do
  version "$version"
  sha256 "$(shasum -a 256 "$dmg" | cut -d' ' -f1)"

  url "https://github.com/adetxt/bungur/releases/download/v#{version}/Bungur-#{version}.dmg"
  name "Bungur"
  desc "Terminal emulator"
  homepage "https://github.com/adetxt/bungur"

  auto_updates true
  depends_on macos: :sequoia

  app "Bungur.app"

  zap trash: [
    "~/Library/Application Support/com.adetxt.bungur",
    "~/Library/Caches/com.adetxt.bungur",
    "~/Library/Preferences/com.adetxt.bungur.plist",
    "~/Library/Saved Application State/com.adetxt.bungur.savedState",
  ]
end
CASK
fi
(cd dist && shasum -a 256 "Bungur-$version.dmg" > "Bungur-$version.dmg.sha256")
echo "$dmg"
