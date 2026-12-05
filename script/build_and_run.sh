#!/usr/bin/env bash
# script/build_and_run.sh — kill, build, launch Swiftify

set -euo pipefail

MODE="${1:-run}"
APP_NAME="Swiftify"
PROJECT="Swiftify.xcodeproj"
SCHEME="Swiftify"
CONFIG="Debug"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

pkill -x "$APP_NAME" >/dev/null 2>&1 || true

echo "Building $SCHEME ($CONFIG)…"
xcodebuild \
  -scheme "$SCHEME" \
  -project "$ROOT_DIR/$PROJECT" \
  -configuration "$CONFIG" \
  -allowProvisioningUpdates \
  build

BUILD_DIR=$(xcodebuild \
  -scheme "$SCHEME" \
  -project "$ROOT_DIR/$PROJECT" \
  -configuration "$CONFIG" \
  -showBuildSettings 2>/dev/null \
  | awk '/BUILT_PRODUCTS_DIR/{print $3; exit}')

APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
BUNDLE_ID="rvdh.Swiftify"

open_app() {
  /usr/bin/open -n "$APP_BUNDLE"
}

case "$MODE" in
  run)
    open_app
    ;;
  --debug|debug)
    lldb -- "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
    ;;
  --logs|logs)
    open_app
    /usr/bin/log stream --info --style compact --predicate "process == \"$APP_NAME\""
    ;;
  --telemetry|telemetry)
    open_app
    /usr/bin/log stream --info --style compact --predicate "subsystem == \"$BUNDLE_ID\""
    ;;
  --verify|verify)
    open_app
    sleep 1
    pgrep -x "$APP_NAME" >/dev/null && echo "$APP_NAME is running" || echo "$APP_NAME did not start"
    ;;
  *)
    echo "usage: $0 [run|--debug|--logs|--telemetry|--verify]" >&2
    exit 2
    ;;
esac
