#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-sim-x86_64}" # sim-x86_64 | sim-arm64 | device | all
TOOLCHAIN_ROOT="$HOME/.local/legado-toolchain"
export PATH="$TOOLCHAIN_ROOT/tools/bin:$PATH"

JDK26_HOME="$TOOLCHAIN_ROOT/jdk26/Contents/Home"
MOBILE_SRC="$TOOLCHAIN_ROOT/src/openjdk-mobile"
LIBFFI_OUT="$TOOLCHAIN_ROOT/libffi-ios"
CUPS_INC="$(xcrun --sdk macosx --show-sdk-path)/usr/include"
NCPU="$(sysctl -n hw.ncpu)"

if [ ! -d "$MOBILE_SRC" ]; then
  echo "ERROR: $MOBILE_SRC not found. Run OpenJdkMobile/scripts/setup_toolchain.sh first." >&2
  exit 1
fi

patch_ios_framework_dlopen() {
  echo ">>> Patching OpenJDK Mobile dlopen(NULL, RTLD_FIRST) -> dladdr() for embedded iOS framework..."
  python3 - "$MOBILE_SRC" <<'PY'
from pathlib import Path
import sys

root = Path(sys.argv[1])

# 1. os_posix.cpp: os::get_default_process_handle()
os_posix = root / "src/hotspot/os/posix/os_posix.cpp"
text1 = os_posix.read_text(encoding="utf-8")
marker1 = "dladdr((const void*)&os::get_default_process_handle"
old1 = "  return (void*)::dlopen(nullptr, RTLD_FIRST);"
new1 = """  Dl_info dli;
  if (::dladdr((const void*)&os::get_default_process_handle, &dli) != 0 && dli.dli_fname != nullptr) {
    void* h = ::dlopen(dli.dli_fname, RTLD_LAZY | RTLD_LOCAL);
    if (h != nullptr) {
      return h;
    }
  }
  return RTLD_DEFAULT;"""
if marker1 in text1:
  print("os_posix.cpp already patched.")
elif old1 in text1:
  os_posix.write_text(text1.replace(old1, new1, 1), encoding="utf-8")
  print("Patched os_posix.cpp successfully.")
else:
  sys.exit(f"ERROR: Could not find expected RTLD_FIRST pattern in {os_posix}")

# 2. jni_util_md.c: getProcessHandle()
jni_util = root / "src/java.base/unix/native/libjava/jni_util_md.c"
text2 = jni_util.read_text(encoding="utf-8")
marker2 = "dladdr((const void*)&getProcessHandle"
old2 = "    procHandle = (void*)dlopen(NULL, RTLD_FIRST);"
new2 = """    Dl_info dli;
    if (dladdr((const void*)&getProcessHandle, &dli) != 0 && dli.dli_fname != NULL) {
        procHandle = dlopen(dli.dli_fname, RTLD_LAZY | RTLD_LOCAL);
    }
    if (procHandle == NULL) {
        procHandle = RTLD_DEFAULT;
    }"""
if marker2 in text2:
  print("jni_util_md.c already patched.")
elif old2 in text2:
  jni_util.write_text(text2.replace(old2, new2, 1), encoding="utf-8")
  print("Patched jni_util_md.c successfully.")
else:
  sys.exit(f"ERROR: Could not find expected RTLD_FIRST pattern in {jni_util}")
PY
}

patch_ios_framework_dlopen

build_slice() {
  local conf_name="$1"
  local target_triple="$2"
  local sdk_name="$3"
  local ffi_dir="$4"
  local extra_flags="$5"
  local cpp_arch="$6"

  local sdk_path
  sdk_path="$(xcrun --sdk "$sdk_name" --show-sdk-path)"

  echo "============================================================"
  echo ">>> Configuring OpenJDK Mobile: $conf_name ($target_triple)"
  echo "============================================================"
  (
    cd "$MOBILE_SRC"
    if [ ! -f "build/$conf_name/spec.gmk" ]; then
      local -a cfg_args=(
        --with-conf-name="$conf_name"
        --with-boot-jdk="$JDK26_HOME"
        --with-jobs="$NCPU"
        --disable-warnings-as-errors
        --enable-headless-only
        --openjdk-target="$target_triple"
        --with-jvm-variants=zero
        --with-sysroot="$sdk_path"
        --with-libffi-include="$ffi_dir/include"
        --with-libffi-lib="$ffi_dir"
        --with-cups-include="$CUPS_INC"
      )
      if [ -n "${OPENJDK_BUILD_JDK:-}" ] && [ -x "${OPENJDK_BUILD_JDK}/bin/java" ]; then
        echo ">>> Reusing Host Build JDK: $OPENJDK_BUILD_JDK"
        cfg_args+=(--with-build-jdk="$OPENJDK_BUILD_JDK")
      fi
      if [ -n "$extra_flags" ]; then
        cfg_args+=(
          --with-extra-cflags="$extra_flags"
          --with-extra-cxxflags="$extra_flags"
          --with-extra-ldflags="$extra_flags"
        )
      fi
      if [ -n "$cpp_arch" ]; then
        CPP="/usr/bin/clang -arch $cpp_arch -E" CXXCPP="/usr/bin/clang++ -arch $cpp_arch -E" \
          bash configure "${cfg_args[@]}"
      else
        bash configure "${cfg_args[@]}"
      fi
    else
      echo ">>> Reusing existing configure: build/$conf_name/spec.gmk"
    fi

    echo ">>> Building static-libs-image for $conf_name..."
    make CONF="$conf_name" JOBS="$NCPU" static-libs-image
  )

  echo ">>> Static libs produced for $conf_name:"
  ls -lh "$MOBILE_SRC/build/$conf_name/images/static-libs/lib/"*.a "$MOBILE_SRC/build/$conf_name/images/static-libs/lib/zero/libjvm.a"
}

case "$MODE" in
  sim-x86_64)
    build_slice \
      "iossim-x86_64-zero-release" \
      "x86_64-macos-ios" \
      "iphonesimulator" \
      "$LIBFFI_OUT/simulator-x86_64" \
      "-target x86_64-apple-ios16.0-simulator -mios-simulator-version-min=16.0" \
      "x86_64"
    ;;
  sim-arm64)
    build_slice \
      "iossim-arm64-zero-release" \
      "aarch64-macos-ios" \
      "iphonesimulator" \
      "$LIBFFI_OUT/simulator-arm64" \
      "-target arm64-apple-ios16.0-simulator -mios-simulator-version-min=16.0" \
      "arm64"
    ;;
  device)
    build_slice \
      "ios-aarch64-zero-release" \
      "aarch64-macos-ios" \
      "iphoneos" \
      "$LIBFFI_OUT/device" \
      "-target arm64-apple-ios16.0 -mios-version-min=16.0" \
      "arm64"
    ;;
  all)
    "$0" sim-x86_64
    "$0" device
    ;;
  *)
    echo "Usage: $0 [sim-x86_64|sim-arm64|device|all]" >&2
    exit 1
    ;;
esac
