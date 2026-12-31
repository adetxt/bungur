# Builds Bungur's Linux packages without a Linux machine:
#
#   docker build -t bungur-linux packaging/linux
#   docker run --rm -v "$PWD":/src -w /src bungur-linux tools/package-linux.sh --deb --appimage
#
# The packages appear in dist/linux, for the processor type of the machine that runs Docker.
FROM debian:trixie-slim
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    clang lld llvm ca-certificates curl git unzip pkg-config file binutils libc6-dev \
    libwayland-dev libxkbcommon-dev libxcb1-dev libxcb-randr0-dev libfreetype-dev libharfbuzz-dev libfontconfig-dev libdbus-1-dev \
    imagemagick desktop-file-utils appstream dpkg-dev squashfs-tools zsh \
 && rm -rf /var/lib/apt/lists/*
RUN set -e; cd /tmp; \
    case $(uname -m) in \
      aarch64) b=arm64 bs=657610f36a2c0b04148a651f2f1308f58ef304e11f2991a4b7e0ad2207db1bce; w=aarch64 ws=015fcdf1dbae82e614a783cc38017e5399ae0927a889fe9b69c9b664bc61b47a ;; \
      x86_64) b=x86_64 bs=6722f48ec0407017595c0539682077132385607710f1657e3766884a6483365b; w=x86_64 ws=95a4d90c071005a98d03eab348beaa6b07e16eb00d1dcdb9f8348f75eb97ec5a ;; \
    esac; \
    curl -fsSL -o blood.tgz https://github.com/anomalyco/blood/releases/download/v0.0.28/blood-0.0.28-linux-$b.tar.gz; \
    curl -fsSL -o wgpu.zip https://github.com/gfx-rs/wgpu-native/releases/download/v29.0.1.1/wgpu-linux-$w-release.zip; \
    printf '%s  blood.tgz\n%s  wgpu.zip\n' $bs $ws | sha256sum -c -; \
    mkdir -p /opt/blood /opt/wgpu; tar -xzf blood.tgz -C /opt/blood; unzip -q wgpu.zip -d /opt/wgpu; \
    cp -R /opt/wgpu/include/. /usr/local/include/; cp /opt/wgpu/lib/libwgpu_native.so /usr/local/lib/; ldconfig; rm blood.tgz wgpu.zip; \
    curl -fsSL -o tool https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-$w.AppImage; \
    chmod +x tool; ./tool --appimage-extract >/dev/null; mv squashfs-root /opt/appimagetool; ln -s /opt/appimagetool/AppRun /usr/local/bin/appimagetool; rm tool
ENV PATH=/opt/blood:$PATH
