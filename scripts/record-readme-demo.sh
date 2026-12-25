#!/bin/sh
# Renders Popback's animated product walkthrough (H.264 MP4 + looping GIF) headlessly from DebugDemoSeeder.
#
# Usage:
#   ./scripts/record-readme-demo.sh
#   ./scripts/record-readme-demo.sh --locale=zh-CN
#   ./scripts/record-readme-demo.sh --no-captions --out-dir=dist/readme-demo
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
DERIVED_DATA="${DERIVED_DATA:-$ROOT/build/DerivedData}"
APP_BIN="$DERIVED_DATA/Build/Products/Debug/PopbackDev.app/Contents/MacOS/PopbackDev"
LOCALE="en"
OUT_DIR="$ROOT/dist/readme-demo"
CUSTOM_OUT_DIR=0
EXTRA_FLAGS=""

for arg in "$@"; do
  case "$arg" in
    --locale=*)
      LOCALE="${arg#*=}"
      ;;
    --out-dir=*)
      OUT_DIR="${arg#*=}"
      CUSTOM_OUT_DIR=1
      ;;
    --no-captions)
      EXTRA_FLAGS="$EXTRA_FLAGS --no-captions"
      ;;
    *)
      echo "Unknown option: $arg" >&2
      echo "Usage: $0 [--locale=en|zh-CN] [--no-captions] [--out-dir=PATH]" >&2
      exit 1
      ;;
  esac
done

case "$LOCALE" in
  zh*|ZH*)
    APPLE_LANG="zh-Hans"
    ;;
  *)
    APPLE_LANG="en"
    ;;
esac

cd "$ROOT"

xcodegen generate
xcodebuild \
  -project Popback.xcodeproj \
  -scheme Popback \
  -configuration Debug \
  -destination 'platform=macOS' \
  -derivedDataPath "$DERIVED_DATA" \
  build

mkdir -p "$OUT_DIR"

# shellcheck disable=SC2086
"$APP_BIN" --render-demo-video "$OUT_DIR" --demo-locale "$APPLE_LANG" $EXTRA_FLAGS -AppleLanguages "($APPLE_LANG)"

if [ "$CUSTOM_OUT_DIR" -eq 0 ] && [ "$APPLE_LANG" = "en" ]; then
  cp "$OUT_DIR/popback-demo.gif" "$ROOT/docs/images/popback-demo.gif"
fi

echo "Rendered Popback demo video & GIF:"
ls -lh "$OUT_DIR/popback-demo.mp4" "$OUT_DIR/popback-demo.gif"
