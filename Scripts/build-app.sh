#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
APP_NAME="AudioStage"
BUILD_CONFIG="${BUILD_CONFIG:-release}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
APP_BUNDLE="${APP_OUTPUT_DIR:-${PROJECT_DIR}/build}/${APP_NAME}.app"

cd "${PROJECT_DIR}"

echo "==> Building ${APP_NAME} (${BUILD_CONFIG}, arm64)..."
# CLT SwiftBuild passes --sysroot to clang, but without an explicit -isysroot
# this toolchain records the deployment target as the SDK in LC_BUILD_VERSION.
SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version)"
BUILD_ARGS=(-c "${BUILD_CONFIG}" --arch arm64 --sdk "${SDK_PATH}"
    -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "${SDK_PATH}")
swift build "${BUILD_ARGS[@]}"

BIN_PATH="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)/${APP_NAME}"
if [[ ! -f "${BIN_PATH}" ]]; then
    echo "Error: compiled binary not found at ${BIN_PATH}" >&2
    exit 1
fi

MIN_OS="$(plutil -extract LSMinimumSystemVersion raw Resources/Info.plist)"
LOAD_COMMAND="$(xcrun vtool -show-build "${BIN_PATH}")"
if [[ "$(awk '$1=="minos" {print $2}' <<< "$LOAD_COMMAND")" != "$MIN_OS" ||
      "$(awk '$1=="sdk" {print $2}' <<< "$LOAD_COMMAND")" != "$SDK_VERSION" ]]; then
    echo "Expected macOS $MIN_OS, SDK $SDK_VERSION; got: $LOAD_COMMAND" >&2
    exit 1
fi

echo "==> Assembling ${APP_BUNDLE} (macOS $MIN_OS, SDK $SDK_VERSION)..."
mkdir -p "$(dirname "${APP_BUNDLE}")"
# Never erase an existing candidate. Use a fresh APP_OUTPUT_DIR for another build.
mkdir "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS"
mkdir -p "${APP_BUNDLE}/Contents/Resources/licenses"
RES="${APP_BUNDLE}/Contents/Resources"
mkdir -p "$RES/MovableDSP"
for item in licenses/{UpmixRT,Apache-2.0,ROOM_LICENSES}.txt MovableDSP/{Ideal.f32,NOTICE.txt}; do
    cp "$PROJECT_DIR/Resources/$item" "$RES/$item"
    cmp "$PROJECT_DIR/Resources/$item" "$RES/$item"
done
[[ $(shasum -a 256 "$RES/MovableDSP/Ideal.f32" | cut -d' ' -f1) == e6bbaa6fbac5de5b7b0fa0e3132846ecfb51f87af3ca7608ae67e1dda8f8464a ]]

cp "${BIN_PATH}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
# Debug symbols name the folders of this Mac.
strip -S "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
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
codesign --verify --strict --verbose=2 "${APP_BUNDLE}"

echo "==> Done: ${APP_BUNDLE}"
