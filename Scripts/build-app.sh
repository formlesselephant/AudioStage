#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
APP_NAME="AudioStage"
BUILD_CONFIG="${BUILD_CONFIG:-release}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
APP_BUNDLE="${PROJECT_DIR}/build/${APP_NAME}.app"

cd "${PROJECT_DIR}"

echo "==> Building ${APP_NAME} (${BUILD_CONFIG}, arm64)..."
swift build -c "${BUILD_CONFIG}" --arch arm64 --disable-sandbox

BIN_PATH="$(swift build -c "${BUILD_CONFIG}" --arch arm64 --disable-sandbox --show-bin-path)/${APP_NAME}"
if [[ ! -f "${BIN_PATH}" ]]; then
    echo "Error: compiled binary not found at ${BIN_PATH}" >&2
    exit 1
fi

echo "==> Assembling ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS"
mkdir -p "${APP_BUNDLE}/Contents/Resources"

cp "${BIN_PATH}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
cp "${PROJECT_DIR}/Resources/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"
if [[ -f "${PROJECT_DIR}/Resources/AppIcon.icns" ]]; then
    cp "${PROJECT_DIR}/Resources/AppIcon.icns" "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
fi
printf 'APPL????' > "${APP_BUNDLE}/Contents/PkgInfo"

echo "==> Signing ${APP_BUNDLE} (identity: ${SIGN_IDENTITY})..."
codesign --force --sign "${SIGN_IDENTITY}" \
    --entitlements "${PROJECT_DIR}/Resources/Entitlements.plist" \
    "${APP_BUNDLE}"

echo "==> Verifying signature..."
codesign --verify --verbose=2 "${APP_BUNDLE}"

echo "==> Done: ${APP_BUNDLE}"
