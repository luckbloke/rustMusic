#!/usr/bin/env bash
# 构建声澜音乐 Android APK：交叉编译 Rust 核心 + Flutter 打包。
#
# 用法：
#   ./scripts/build_android.sh              # 全部 ABI
#   ./scripts/build_android.sh arm64-v8a    # 只构建一个 ABI
#   SKIP_FLUTTER=1 ./scripts/build_android.sh
#   TTS_MODEL=bundled ./scripts/build_android.sh   # 把离线歌声模型打进 APK
#   TTS_MODEL_SOURCE=/path/to/tts_model             # 指定模型来源目录
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
NATIVE_DIR="$ROOT/native"
APP_DIR="$ROOT/app"
JNI_ROOT="$APP_DIR/android/app/src/main/jniLibs"
NDK_VERSION="${NDK_VERSION:-28.2.13676358}"
ABI_FILTER="${1:-all}"

SDK_ROOT="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
NDK="${ANDROID_NDK_HOME:-${SDK_ROOT:+$SDK_ROOT/ndk/$NDK_VERSION}}"

if [[ -z "${NDK:-}" || ! -d "$NDK" ]]; then
  echo "错误：找不到 NDK。请设置 ANDROID_NDK_HOME 或 ANDROID_HOME（NDK $NDK_VERSION）。" >&2
  exit 1
fi

# 主机标签按实际存在的目录探测：MSYS/Git Bash 下 uname 会报 MINGW64_NT-*，
# 直接按 linux-x86_64 找会扑空（Windows NDK 目录是 windows-x86_64）。
prebuilt="$NDK/toolchains/llvm/prebuilt"
for candidate in darwin-arm64 darwin-x86_64 linux-x86_64 windows-x86_64; do
  if [[ -d "$prebuilt/$candidate" ]]; then
    HOST_TAG="$candidate"
    break
  fi
done
if [[ -z "${HOST_TAG:-}" ]]; then
  echo "错误：无法识别 NDK 主机目录（$prebuilt 下没有预置工具链）。" >&2
  ls "$prebuilt" >&2 || true
  exit 1
fi

CLANG_BIN="$NDK/toolchains/llvm/prebuilt/$HOST_TAG/bin"
if [[ ! -x "$CLANG_BIN/clang" ]]; then
  echo "错误：找不到 NDK clang：$CLANG_BIN" >&2
  exit 1
fi

echo "==> 项目根目录: $ROOT"
echo "==> NDK: $NDK"
echo "==> Host: $HOST_TAG"

build_abi() {
  local abi="$1"
  local target="$2"
  local clang_triple="$3"
  local env_name
  env_name="CARGO_TARGET_$(echo "$target" | tr '[:lower:]-' '[:upper:]_')_LINKER"

  echo ""
  echo "==> 编译 Rust: $target -> $abi"
  export "$env_name"="$CLANG_BIN/clang"
  export RUSTFLAGS="-C link-arg=--target=$clang_triple -C link-arg=-Wl,-z,max-page-size=16384"

  ( cd "$NATIVE_DIR" && cargo build --release --target "$target" )

  local built="$NATIVE_DIR/target/$target/release/libmelody_native.so"
  if [[ ! -f "$built" ]]; then
    echo "错误：未找到编译产物 $built" >&2
    exit 1
  fi
  mkdir -p "$JNI_ROOT/$abi"
  cp "$built" "$JNI_ROOT/$abi/libmelody_native.so"
  echo "    已复制 -> $JNI_ROOT/$abi/libmelody_native.so"
}

build_all() {
  if [[ "$ABI_FILTER" == "all" || "$ABI_FILTER" == "arm64-v8a" ]]; then
    build_abi "arm64-v8a" "aarch64-linux-android" "aarch64-linux-android24"
  fi
  if [[ "$ABI_FILTER" == "all" || "$ABI_FILTER" == "armeabi-v7a" ]]; then
    build_abi "armeabi-v7a" "armv7-linux-androideabi" "armv7a-linux-androideabi24"
  fi
  if [[ "$ABI_FILTER" == "all" || "$ABI_FILTER" == "x86_64" ]]; then
    build_abi "x86_64" "x86_64-linux-android" "x86_64-linux-android24"
  fi
}

build_all

if [[ "${SKIP_FLUTTER:-0}" == "1" ]]; then
  echo ""
  echo "==> 已跳过 Flutter 打包（SKIP_FLUTTER=1）。"
  exit 0
fi

# ---- 离线歌声模型：lite（默认）/ bundled（打进 APK） ------------------------
TTS_ASSETS_DIR="$APP_DIR/assets/tts_model"

set_tts_assets() {
  local mode="$1"
  local pubspec="$APP_DIR/pubspec.yaml"
  python3 - "$pubspec" "$mode" <<'PYEOF'
import io, re, sys
pubspec, mode = sys.argv[1], sys.argv[2]
text = io.open(pubspec, encoding='utf-8').read()
block = ''
if mode == 'bundled':
    block = '    - assets/tts_model/model.onnx\n    - assets/tts_model/tokens.txt\n'
# 末尾标记要连缩进一起捕获，否则 lite 还原后注释会顶到行首、块结构变形。
pattern = r'(?s)([ \t]*# BEGIN tts-assets[^\n]*\r?\n).*?([ \t]*# END tts-assets)'
if not re.search(pattern, text):
    sys.exit('pubspec.yaml 里找不到 tts-assets 标记块')
out = re.sub(pattern, lambda m: m.group(1) + block + m.group(2), text)
io.open(pubspec, 'w', encoding='utf-8').write(out)
PYEOF
}

if [[ "${TTS_MODEL:-lite}" == "bundled" ]]; then
  SRC="${TTS_MODEL_SOURCE:-}"
  if [[ -z "$SRC" ]]; then
    for cand in "$HOME/models/tts_model" "$ROOT/native/testdata/tts_model"; do
      if [[ -f "$cand/model.onnx" ]]; then SRC="$cand"; break; fi
    done
  fi
  if [[ -z "$SRC" || ! -f "$SRC/model.onnx" ]]; then
    echo "错误：找不到离线歌声模型 model.onnx。请设置 TTS_MODEL_SOURCE。" >&2
    exit 1
  fi
  mkdir -p "$TTS_ASSETS_DIR"
  cp "$SRC/model.onnx" "$SRC/tokens.txt" "$TTS_ASSETS_DIR/"
  set_tts_assets bundled
  echo "==> 已加入离线歌声模型（$(du -h "$SRC/model.onnx" | cut -f1)）"
else
  set_tts_assets lite
  echo "==> 轻量包：不含离线歌声模型（设置页可下载）"
fi

cd "$APP_DIR"
echo ""
echo "==> flutter pub get"
flutter pub get
echo ""
echo "==> flutter build apk --release"
flutter build apk --release

# 还原为轻量配置，避免下次误打包 170 MB。
set_tts_assets lite
if [[ "${TTS_KEEP_ASSETS:-0}" != "1" ]]; then
  rm -rf "$TTS_ASSETS_DIR"
fi

APK="$APP_DIR/build/app/outputs/flutter-apk/app-release.apk"
if [[ -f "$APK" ]]; then
  echo ""
  echo "==> 构建完成：$APK"
  echo "    安装：adb install -r \"$APK\""
else
  echo "错误：构建结束，但未找到 app-release.apk。" >&2
  exit 1
fi
