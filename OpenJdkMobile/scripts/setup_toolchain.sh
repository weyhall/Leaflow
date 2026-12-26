#!/usr/bin/env bash
set -euo pipefail

TOOLCHAIN_ROOT="$HOME/.local/legado-toolchain"
DL_DIR="$TOOLCHAIN_ROOT/downloads"
TOOLS_PREFIX="$TOOLCHAIN_ROOT/tools"
SRC_DIR="$TOOLCHAIN_ROOT/src"
LIBFFI_SLICES="${LEAFLOW_LIBFFI_SLICES:-all}" # all | device
mkdir -p "$DL_DIR" "$TOOLS_PREFIX/bin" "$SRC_DIR"
export PATH="$TOOLS_PREFIX/bin:$PATH"

HOST_ARCH="$(uname -m)"
if [ "$HOST_ARCH" = "arm64" ] || [ "$HOST_ARCH" = "aarch64" ]; then
  JDK_ARCH="aarch64"
else
  JDK_ARCH="x64"
fi

fetch_any() {
  local out="$1"
  shift
  if [ -f "$out" ]; then
    return 0
  fi
  for url in "$@"; do
    echo ">>> Downloading $(basename "$out") from $url..."
    if curl --retry 3 --retry-delay 2 -fL --progress-bar "$url" -o "$out.tmp"; then
      mv "$out.tmp" "$out"
      return 0
    fi
    rm -f "$out.tmp"
    echo ">>> Download failed, trying fallback..."
  done
  echo "ERROR: Failed to download $(basename "$out") from all mirrors" >&2
  return 1
}

# 1. OpenJDK 26 Boot JDK for openjdk/mobile (native host arch: aarch64 on Apple Silicon, x64 on Intel)
JDK26_DIR="$TOOLCHAIN_ROOT/jdk26"
if [ ! -x "$JDK26_DIR/Contents/Home/bin/java" ]; then
  JDK26_TGZ="$DL_DIR/openjdk-26_macos-${JDK_ARCH}_bin.tar.gz"
  ADOPTIUM_JDK26="https://api.adoptium.net/v3/binary/latest/26/ga/mac/${JDK_ARCH}/jdk/hotspot/normal/eclipse"
  HUAWEI_JDK26="https://mirrors.huaweicloud.com/openjdk/26.0.2/openjdk-26.0.2_macos-${JDK_ARCH}_bin.tar.gz"
  rm -f "$DL_DIR/OpenJDK26U-jdk_x64_mac_hotspot_26.0.2.1_1.tar.gz.tmp"
  if [ "${CI:-false}" = "true" ]; then
    fetch_any "$JDK26_TGZ" "$ADOPTIUM_JDK26" "$HUAWEI_JDK26"
  else
    fetch_any "$JDK26_TGZ" "$HUAWEI_JDK26" "$ADOPTIUM_JDK26"
  fi
  rm -rf "$JDK26_DIR" "$DL_DIR/jdk26-extract"
  mkdir -p "$DL_DIR/jdk26-extract"
  tar xzf "$JDK26_TGZ" -C "$DL_DIR/jdk26-extract"
  EXTRACTED_JDK="$(find "$DL_DIR/jdk26-extract" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
  if [ -z "$EXTRACTED_JDK" ]; then
    echo "ERROR: No directory found inside $JDK26_TGZ" >&2
    exit 1
  fi
  mv "$EXTRACTED_JDK" "$JDK26_DIR"
  rmdir "$DL_DIR/jdk26-extract"
fi
echo ">>> Boot JDK 26 ($JDK_ARCH): $("$JDK26_DIR/Contents/Home/bin/java" -version 2>&1 | head -n 1)"

# 2. GNU M4 1.4.19 (required by autoconf 2.72)
if [ ! -x "$TOOLS_PREFIX/bin/m4" ]; then
  M4_TGZ="$DL_DIR/m4-1.4.19.tar.gz"
  if [ "${CI:-false}" = "true" ]; then
    fetch_any "$M4_TGZ" "https://ftpmirror.gnu.org/gnu/m4/m4-1.4.19.tar.gz" "https://mirrors.aliyun.com/gnu/m4/m4-1.4.19.tar.gz"
  else
    fetch_any "$M4_TGZ" "https://mirrors.aliyun.com/gnu/m4/m4-1.4.19.tar.gz" "https://ftpmirror.gnu.org/gnu/m4/m4-1.4.19.tar.gz"
  fi
  rm -rf "$SRC_DIR/m4-1.4.19"
  tar xzf "$M4_TGZ" -C "$SRC_DIR"
  (cd "$SRC_DIR/m4-1.4.19" && ./configure --prefix="$TOOLS_PREFIX" --quiet && make -j"$(sysctl -n hw.ncpu)" >/dev/null && make install >/dev/null)
fi
echo ">>> M4: $("$TOOLS_PREFIX/bin/m4" --version | head -n 1)"

# 3. GNU Autoconf 2.72 (required by OpenJDK configure)
if [ ! -x "$TOOLS_PREFIX/bin/autoconf" ]; then
  AC_TGZ="$DL_DIR/autoconf-2.72.tar.gz"
  if [ "${CI:-false}" = "true" ]; then
    fetch_any "$AC_TGZ" "https://ftpmirror.gnu.org/gnu/autoconf/autoconf-2.72.tar.gz" "https://mirrors.aliyun.com/gnu/autoconf/autoconf-2.72.tar.gz"
  else
    fetch_any "$AC_TGZ" "https://mirrors.aliyun.com/gnu/autoconf/autoconf-2.72.tar.gz" "https://ftpmirror.gnu.org/gnu/autoconf/autoconf-2.72.tar.gz"
  fi
  rm -rf "$SRC_DIR/autoconf-2.72"
  tar xzf "$AC_TGZ" -C "$SRC_DIR"
  (cd "$SRC_DIR/autoconf-2.72" && M4="$TOOLS_PREFIX/bin/m4" ./configure --prefix="$TOOLS_PREFIX" --quiet && make -j"$(sysctl -n hw.ncpu)" >/dev/null && make install >/dev/null)
fi
echo ">>> Autoconf: $("$TOOLS_PREFIX/bin/autoconf" --version | head -n 1)"

# 4. GNU Make 4.4.1 (OpenJDK requires GNU Make >= 4.0)
if [ ! -x "$TOOLS_PREFIX/bin/make" ]; then
  MAKE_TGZ="$DL_DIR/make-4.4.1.tar.gz"
  if [ "${CI:-false}" = "true" ]; then
    fetch_any "$MAKE_TGZ" "https://ftpmirror.gnu.org/gnu/make/make-4.4.1.tar.gz" "https://mirrors.aliyun.com/gnu/make/make-4.4.1.tar.gz"
  else
    fetch_any "$MAKE_TGZ" "https://mirrors.aliyun.com/gnu/make/make-4.4.1.tar.gz" "https://ftpmirror.gnu.org/gnu/make/make-4.4.1.tar.gz"
  fi
  rm -rf "$SRC_DIR/make-4.4.1"
  tar xzf "$MAKE_TGZ" -C "$SRC_DIR"
  (cd "$SRC_DIR/make-4.4.1" && ./configure --prefix="$TOOLS_PREFIX" --quiet && make -j"$(sysctl -n hw.ncpu)" >/dev/null && make install >/dev/null)
fi
echo ">>> GNU Make: $("$TOOLS_PREFIX/bin/make" --version | head -n 1)"

# 5. Gradle 8.13 (for building unmodified Legado Kotlin core JAR)
GRADLE_DIR="$TOOLCHAIN_ROOT/gradle"
if [ ! -x "$GRADLE_DIR/bin/gradle" ]; then
  GRADLE_ZIP="$DL_DIR/gradle-8.13-bin.zip"
  if [ "${CI:-false}" = "true" ]; then
    fetch_any "$GRADLE_ZIP" "https://services.gradle.org/distributions/gradle-8.13-bin.zip" "https://mirrors.cloud.tencent.com/gradle/gradle-8.13-bin.zip"
  else
    fetch_any "$GRADLE_ZIP" "https://mirrors.cloud.tencent.com/gradle/gradle-8.13-bin.zip" "https://services.gradle.org/distributions/gradle-8.13-bin.zip"
  fi
  rm -rf "$GRADLE_DIR" "$DL_DIR/gradle-extract"
  mkdir -p "$DL_DIR/gradle-extract"
  unzip -q "$GRADLE_ZIP" -d "$DL_DIR/gradle-extract"
  mv "$DL_DIR/gradle-extract"/gradle-* "$GRADLE_DIR"
  rmdir "$DL_DIR/gradle-extract"
fi
echo ">>> Gradle: $(JAVA_HOME="$TOOLCHAIN_ROOT/jdk21/Contents/Home" "$GRADLE_DIR/bin/gradle" --version | grep '^Gradle ')"

# 6. libffi 3.5.2 (clean autotools cross-build for iOS device arm64 [+ simulator x86_64/arm64])
LIBFFI_OUT="$TOOLCHAIN_ROOT/libffi-ios"
NEED_LIBFFI=false
if [ ! -f "$LIBFFI_OUT/device/libffi.a" ]; then
  NEED_LIBFFI=true
fi
if [ "$LIBFFI_SLICES" != "device" ]; then
  if [ ! -f "$LIBFFI_OUT/simulator-x86_64/libffi.a" ] || [ ! -f "$LIBFFI_OUT/simulator-arm64/libffi.a" ]; then
    NEED_LIBFFI=true
  fi
fi

if [ "$NEED_LIBFFI" = "true" ]; then
  FFI_TGZ="$DL_DIR/libffi-3.5.2.tar.gz"
  fetch_any "$FFI_TGZ" "https://github.com/libffi/libffi/releases/download/v3.5.2/libffi-3.5.2.tar.gz"
  rm -rf "$SRC_DIR/libffi-3.5.2"
  tar xzf "$FFI_TGZ" -C "$SRC_DIR"

  build_libffi_slice() {
    local name="$1"
    local host_triple="$2"
    local sdk="$3"
    local arch="$4"
    local minflag="$5"
    local sdk_path
    sdk_path="$(xcrun --sdk "$sdk" --show-sdk-path)"
    local bdir="$SRC_DIR/libffi-3.5.2/build-$name"
    local prefix="$LIBFFI_OUT/$name"
    rm -rf "$bdir" "$prefix"
    mkdir -p "$bdir" "$prefix/include"
    local cc
    cc="$(xcrun --sdk "$sdk" --find clang)"
    local cflags="-arch $arch -isysroot $sdk_path $minflag -O2"
    echo ">>> Building libffi 3.5.2 ($name)..."
    (
      cd "$bdir"
      CC="$cc" CXX="$cc++" CFLAGS="$cflags" CXXFLAGS="$cflags" LDFLAGS="$cflags" \
        ../configure --host="$host_triple" --prefix="$prefix/stage" \
        --enable-static --disable-shared --disable-docs --quiet
      make -j"$(sysctl -n hw.ncpu)" >/dev/null
      make install >/dev/null
    )
    cp "$prefix/stage/lib/libffi.a" "$prefix/libffi.a"
    cp "$prefix/stage/include/"*.h "$prefix/include/"
    rm -rf "$prefix/stage"
  }

  build_libffi_slice "device" "aarch64-apple-darwin" "iphoneos" "arm64" "-mios-version-min=16.0"
  if [ "$LIBFFI_SLICES" != "device" ]; then
    build_libffi_slice "simulator-x86_64" "x86_64-apple-darwin" "iphonesimulator" "x86_64" "-mios-simulator-version-min=16.0"
    build_libffi_slice "simulator-arm64" "aarch64-apple-darwin" "iphonesimulator" "arm64" "-mios-simulator-version-min=16.0"
  fi
fi
echo ">>> libffi device:     $(lipo -info "$LIBFFI_OUT/device/libffi.a")"
if [ "$LIBFFI_SLICES" != "device" ]; then
  echo ">>> libffi sim-x86_64: $(lipo -info "$LIBFFI_OUT/simulator-x86_64/libffi.a")"
  echo ">>> libffi sim-arm64:  $(lipo -info "$LIBFFI_OUT/simulator-arm64/libffi.a")"
fi

# 7. Shallow clone openjdk/mobile
MOBILE_SRC="$SRC_DIR/openjdk-mobile"
if [ ! -d "$MOBILE_SRC/.git" ]; then
  echo ">>> Shallow cloning openjdk/mobile..."
  git clone --depth 1 https://github.com/openjdk/mobile.git "$MOBILE_SRC"
fi
echo ">>> openjdk/mobile HEAD: $(git -C "$MOBILE_SRC" log -1 --oneline)"
echo ">>> ALL TOOLCHAIN PREREQUISITES READY!"
