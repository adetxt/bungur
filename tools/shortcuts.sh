#!/bin/sh
# Builds the Shortcuts actions into the app bundle given as $1, for both kinds of Mac with --universal. Needs Xcode; without it the app has every other
# feature and Shortcuts lists nothing.
set -eu
cd "$(dirname "$0")/.."
app=$1
if ! processor=$(xcrun --find appintentsmetadataprocessor 2>/dev/null); then
    echo "no Xcode found: building without Shortcuts actions"
    exit 0
fi
name=BungurShortcuts
out=build/shortcuts
arch=$(uname -m)
target=$arch-apple-macos15.0
sdk=$(xcrun --sdk macosx --show-sdk-path)
swiftc=$(xcrun --find swiftc)
rm -rf "$out"
mkdir -p "$out" "$app/Contents/Frameworks"
echo '["AppIntent","EntityQuery","AppEntity","TransientEntity","AppEnum","AppShortcutsProvider","DynamicOptionsProvider"]' > "$out/protocols.json"
"$swiftc" -parse-as-library -swift-version 5 -wmo -O -module-name $name -target "$target" -sdk "$sdk" \
    -emit-const-values -Xfrontend -const-gather-protocols-file -Xfrontend "$out/protocols.json" \
    -emit-object -o "$out/$name.o" native/Shortcuts.swift
"$swiftc" -emit-library -target "$target" -sdk "$sdk" -Xlinker -install_name -Xlinker "@rpath/$name.dylib" \
    -o "$app/Contents/Frameworks/$name.dylib" "$out/$name.o"
if [ "${2:-}" = --universal ]; then
    if [ "$arch" = arm64 ]; then other=x86_64; else other=arm64; fi
    lib=$app/Contents/Frameworks/$name.dylib
    "$swiftc" -parse-as-library -swift-version 5 -wmo -O -module-name $name -target "$other-apple-macos15.0" -sdk "$sdk" \
        -emit-library -Xlinker -install_name -Xlinker "@rpath/$name.dylib" -o "$out/$other.dylib" native/Shortcuts.swift
    lipo -create -output "$out/both.dylib" "$lib" "$out/$other.dylib"
    mv "$out/both.dylib" "$lib"
fi
echo "$PWD/native/Shortcuts.swift" > "$out/sources.txt"
ls "$PWD/$out"/*.swiftconstvalues > "$out/values.txt"
: > "$out/none.txt"
"$processor" --output "$app/Contents/Resources" --toolchain-dir "$(dirname "$(dirname "$(dirname "$swiftc")")")" \
    --module-name $name --sdk-root "$sdk" --xcode-version "$(xcodebuild -version | sed -n 's/^Build version //p')" \
    --platform-family macOS --deployment-target 15.0 --target-triple "$target" \
    --source-file-list "$out/sources.txt" --swift-const-vals-list "$out/values.txt" \
    --metadata-file-list "$out/none.txt" --static-metadata-file-list "$out/none.txt" \
    --force --deployment-aware-processing --no-app-shortcuts-localization > "$out/intents.log" 2>&1 || {
    cat "$out/intents.log"
    exit 1
}
echo "built the Shortcuts actions"
