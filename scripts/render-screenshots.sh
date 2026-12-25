#!/bin/sh
# Renders README and onboarding screenshots directly from DebugDemoSeeder.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
DERIVED_DATA="${DERIVED_DATA:-$ROOT/build/DerivedData}"
APP_BIN="$DERIVED_DATA/Build/Products/Debug/PopbackDev.app/Contents/MacOS/PopbackDev"
OUT_DIR=$(mktemp -d "${TMPDIR:-/tmp}/popback-screenshots.XXXXXX")
trap 'rm -rf "$OUT_DIR"' EXIT

cd "$ROOT"

xcodebuild \
  -project Popback.xcodeproj \
  -scheme Popback \
  -configuration Debug \
  -destination 'platform=macOS' \
  -derivedDataPath "$DERIVED_DATA" \
  build

"$APP_BIN" --render-screenshots "$OUT_DIR" -AppleLanguages '(en)'

cp "$OUT_DIR/history.png" "$ROOT/docs/images/history.png"
cp "$OUT_DIR/clip-queue.png" "$ROOT/docs/images/clip-queue.png"
cp "$OUT_DIR/quick-look.png" "$ROOT/docs/images/quick-look.png"
cp "$OUT_DIR/history.png" "$ROOT/Popback/Resources/Assets.xcassets/OnboardingHistoryPreview.imageset/history.png"
cp "$OUT_DIR/clip-queue.png" "$ROOT/Popback/Resources/Assets.xcassets/OnboardingClipQueuePreview.imageset/clip-queue.png"
cp "$OUT_DIR/quick-look.png" "$ROOT/Popback/Resources/Assets.xcassets/OnboardingQuickLookPreview.imageset/quick-look.png"

echo "Updated README and onboarding screenshots from DebugDemoSeeder."
