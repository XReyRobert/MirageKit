#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="MirageDemo"
BUILD_DIR="${ROOT_DIR}/.build"
APP_DIR="${ROOT_DIR}/build/${APP_NAME}.app"
CONTENTS_DIR="${APP_DIR}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
INFO_PLIST_SRC="${ROOT_DIR}/Resources/MirageDemoApp/Info.plist"

echo "Building ${APP_NAME} (release)..."
cd "${ROOT_DIR}"
swift build -c release --product "${APP_NAME}"

echo "Creating app bundle at ${APP_DIR}"
rm -rf "${APP_DIR}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${INFO_PLIST_SRC}" "${CONTENTS_DIR}/Info.plist"
cp "${BUILD_DIR}/release/${APP_NAME}" "${MACOS_DIR}/${APP_NAME}"

echo "App bundle created:"
echo "  ${APP_DIR}"
