#!/bin/sh
# Stages Bungur as an install tree under dist/linux/root/usr, and optionally packs it. Run on Linux.
#
# Usage: tools/package-linux.sh [--binary PATH] [--deb] [--appimage]
#   --binary PATH  package this executable instead of building one
#   --deb          also write dist/linux/bungur_VERSION_ARCH.deb (needs dpkg-deb)
#   --appimage     also write dist/linux/Bungur-ARCH.AppImage (needs appimagetool)
#
# Needs wgpu-native v29 in /usr/local, where Blood accepts its headers from. Its library ships in the package.
# Needs convert or magick for the icon sizes.
set -eu
cd "$(dirname "$0")/.."
binary= deb=0 appimage=0
while [ $# -gt 0 ]; do
    case $1 in
        --binary) binary=$2; shift ;;
        --deb) deb=1 ;;
        --appimage) appimage=1 ;;
        *) echo "unknown option: $1" >&2; exit 2 ;;
    esac
    shift
done
version=$(sed -n 's/^ *version: "\(.*\)"/\1/p' package.blood | head -1)
wgpu=/usr/local
arch=$(uname -m)
id=com.adetxt.bungur
out=dist/linux
root=$out/root
usr=$root/usr
rm -rf "$root"
mkdir -p "$usr/bin" "$usr/lib/bungur" "$usr/share/bungur" "$usr/share/applications" "$usr/share/metainfo"

if [ -z "$binary" ]; then
    # Blood takes its compiler from here; the wrapper lets the program find the library beside it.
    mkdir -p build
    printf '#!/bin/sh\nexec clang -DUI_LINUX_HAS_WGPU=1 -I"%s/include" -L"%s/lib" "-Wl,-rpath,\\$ORIGIN/../lib/bungur" "$@"\n' "$wgpu" "$wgpu" > build/wgpu-clang
    chmod +x build/wgpu-clang
    # "generic" keeps the program from needing the builder's own processor.
    BLOOD_CC="$PWD/build/wgpu-clang" BLOOD_CPU=${BLOOD_CPU:-generic} blood build bungur.main --opt z --lto full -o build/bungur-linux
    binary=build/bungur-linux
fi
install -m 755 "$binary" "$usr/bin/bungur"
install -m 644 "$wgpu/lib/libwgpu_native.so" "$usr/lib/bungur/"
strip --strip-unneeded "$usr/lib/bungur/libwgpu_native.so"
install -m 644 assets/themes.txt assets/THEMES-LICENSE.txt assets/icon.png "$usr/share/bungur/"
commit=$(git rev-parse --short HEAD 2>/dev/null || echo "")
build_date=$(date -u +%Y-%m-%d)
printf 'commit=%s\ndate=%s\n' "$commit" "$build_date" > "$usr/share/bungur/build-info"
cp -R assets/quota "$usr/share/bungur/quota"
cp -R assets/fonts "$usr/share/bungur/fonts"
install -m 644 "packaging/linux/$id.desktop" "$usr/share/applications/"
install -m 644 "packaging/linux/$id.metainfo.xml" "$usr/share/metainfo/"
resize=$(command -v magick || command -v convert)
for n in 16 32 64 128 256 512; do
    mkdir -p "$usr/share/icons/hicolor/${n}x$n/apps"
    "$resize" assets/icon.png -resize "${n}x$n" "$usr/share/icons/hicolor/${n}x$n/apps/$id.png"
done
echo "staged $root"

if [ $deb = 1 ]; then
    case $arch in x86_64) debarch=amd64 ;; aarch64) debarch=arm64 ;; *) debarch=$arch ;; esac
    mkdir -p "$root/DEBIAN"
    cat > "$root/DEBIAN/control" <<CONTROL
Package: bungur
Version: $version
Section: x11
Priority: optional
Architecture: $debarch
Maintainer: Bungur
Depends: libc6 (>= 2.38), libwayland-client0, libxkbcommon0, libxcb1, libxcb-randr0, libfreetype6, libharfbuzz0b, libfontconfig1, libdbus-1-3, libvulkan1
Recommends: xdg-utils, libnotify-bin, zenity | kdialog, curl, git
Description: A fast, native terminal emulator
CONTROL
    printf 'deb\n' > "$usr/share/bungur/install-kind"
    dpkg-deb --root-owner-group --build "$root" "$out/bungur_${version}_$debarch.deb"
    rm -f "$usr/share/bungur/install-kind"
    rm -rf "$root/DEBIAN"
fi

if [ $appimage = 1 ]; then
    dir=$out/Bungur.AppDir
    rm -rf "$dir"
    cp -R "$root" "$dir"
    # appimagetool looks for the older .appdata.xml name.
    cp "$dir/usr/share/metainfo/$id.metainfo.xml" "$dir/usr/share/metainfo/$id.appdata.xml"
    printf 'appimage\n' > "$dir/usr/share/bungur/install-kind"
    ln -s "usr/share/applications/$id.desktop" "$dir/$id.desktop"
    ln -s "usr/share/icons/hicolor/256x256/apps/$id.png" "$dir/$id.png"
    ln -s usr/bin/bungur "$dir/AppRun"
    ARCH=$arch appimagetool "$dir" "$out/Bungur-$arch.AppImage"
fi
