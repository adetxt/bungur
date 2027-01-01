#!/bin/sh
# Makes the disk images people download, one for Apple chips and one for Intel Macs, from the apps that
# tools/bundle.sh and tools/bundle.sh --intel build. Prints their paths.
#
# Usage: tools/release.sh            images for this Mac, signed as the apps are
#        tools/release.sh --notarize  signed with a Developer ID and notarized by Apple
#
# SIGN_IDENTITY   codesign identity (default: the only "Developer ID Application" certificate)
# NOTARY_PROFILE  notarytool keychain profile (default: bungur-notary)
# KEYCHAIN        keychain that holds both (default: the ones macOS looks in)
set -eu
cd "$(dirname "$0")/.."
for app in build/Bungur.app build/intel/Bungur.app; do
    [ -d "$app" ] || { echo "there is no $app: run tools/bundle.sh and tools/bundle.sh --intel first" >&2; exit 1; }
done
identity=${SIGN_IDENTITY:-Developer ID Application}
profile=${NOTARY_PROFILE:-bungur-notary}
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' build/Bungur.app/Contents/Info.plist)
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

# Makes the image of the app $1 for the chip $2, "apple" or "intel": the updater and Homebrew look for these names.
image() {
    app=$1
    dmg=dist/Bungur-$version-$2.dmg
    if [ "$mode" = --notarize ]; then
        for lib in "$app"/Contents/Frameworks/*.dylib; do [ -e "$lib" ] && sign "$lib"; done
        sign --entitlements packaging/macos/Bungur.entitlements "$app"
        codesign --verify --deep --strict "$app" >&2
        ditto -c -k --keepParent "$app" "$work/$2.zip"
        notarize "$work/$2.zip"
        xcrun stapler staple "$app" >&2
    fi
    mkdir "$work/$2"
    ditto "$app" "$work/$2/Bungur.app"
    ln -s /Applications "$work/$2/Applications"
    rm -f "$dmg"
    hdiutil create -quiet -volname Bungur -srcfolder "$work/$2" -fs HFS+ -format ULMO "$dmg"
    if [ "$mode" = --notarize ]; then
        sign "$dmg"
        notarize "$dmg"
        xcrun stapler staple "$dmg" >&2
        spctl --assess --type execute "$app" >&2
    fi
    (cd dist && shasum -a 256 "${dmg#dist/}" > "${dmg#dist/}.sha256")
    echo "$dmg"
}

mkdir -p dist
image build/Bungur.app apple
image build/intel/Bungur.app intel

if [ "$mode" = --notarize ]; then
    sum() { cut -d' ' -f1 "dist/Bungur-$version-$1.dmg.sha256"; }
    # What Homebrew needs to install this version.
    cat > dist/bungur.rb <<CASK
cask "bungur" do
  arch arm: "apple", intel: "intel"

  version "$version"
  sha256 arm:   "$(sum apple)",
         intel: "$(sum intel)"

  url "https://github.com/adetxt/bungur/releases/download/v#{version}/Bungur-#{version}-#{arch}.dmg"
  name "Bungur"
  desc "Terminal emulator"
  homepage "https://bungur.kvcing.workers.dev"

  auto_updates true
  depends_on macos: ">= :sequoia"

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
