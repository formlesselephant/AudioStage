#!/usr/bin/env bash
set -euo pipefail

# Build a self-contained offline macOS (arm64) bundle for AudioStage:
#   - AudioStage.app (signed arm64 Release)
#   - The 12 approved rooms in Scripts/rooms.sha256, with their licenses
#   - Offline third-party dependency:
#       * ZL Equalizer 2.component (AU-only, arm64)
#   BlackHole is not included: its official installer is all rights reserved, so the installer links to the official page.
#   - Complete offline Docs/ library + THIRD_PARTY_LICENSES.txt
#   - One-click offline installer (`安装 AudioStage.command`) + `离线安装说明.txt`
#
# Usage:
#   ./Scripts/build-offline-bundle.sh
#   BRIR_SOURCE_DIR="/path/to/BRIRs" ./Scripts/build-offline-bundle.sh

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

APP_SOURCE="${APP_SOURCE:-${PROJECT_DIR}/build/AudioStage.app}"
BRIR_SOURCE_DIR="${BRIR_SOURCE_DIR:-${HOME}/Library/Application Support/AudioStage/BRIRs}"

if [[ -n "${ZLEQ_SOURCE:-}" ]]; then
    ZLEQ_COMPONENT="${ZLEQ_SOURCE}"
elif [[ -d "/Library/Audio/Plug-Ins/Components/ZL Equalizer 2.component" ]]; then
    ZLEQ_COMPONENT="/Library/Audio/Plug-Ins/Components/ZL Equalizer 2.component"
elif [[ -d "${HOME}/Library/Audio/Plug-Ins/Components/ZL Equalizer 2.component" ]]; then
    ZLEQ_COMPONENT="${HOME}/Library/Audio/Plug-Ins/Components/ZL Equalizer 2.component"
else
    ZLEQ_COMPONENT=""
fi

VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "${PROJECT_DIR}/Resources/Info.plist" 2>/dev/null || echo "3.8.0")"
BUNDLE_NAME="AudioStage-v${VERSION}-Offline-arm64"
STAGE_ROOT="${PROJECT_DIR}/build/offline-staging"
BUNDLE_DIR="${STAGE_ROOT}/${BUNDLE_NAME}"
OUTPUT_ZIP="${PROJECT_DIR}/build/${BUNDLE_NAME}.zip"

echo "==> Packaging AudioStage v${VERSION} Offline Bundle..."

if [[ ! -d "${APP_SOURCE}" ]]; then
    echo "Error: AudioStage.app not found at ${APP_SOURCE}. Run ./Scripts/build-app.sh first." >&2
    exit 1
fi

echo "==> Verifying AudioStage.app code signature..."
codesign --verify --verbose=1 "${APP_SOURCE}"

if [[ ! -d "${BRIR_SOURCE_DIR}" ]]; then
    echo "Error: BRIR source directory not found at ${BRIR_SOURCE_DIR}" >&2
    exit 1
fi

if [[ -z "${ZLEQ_COMPONENT}" || ! -d "${ZLEQ_COMPONENT}" ]]; then
    echo "Error: ZL Equalizer 2.component not found in system or user Components folder." >&2
    exit 1
fi

echo "==> Verifying ZL Equalizer 2.component code signature..."
codesign --verify --deep --verbose=1 "${ZLEQ_COMPONENT}"

rm -rf "${STAGE_ROOT}"
mkdir -p \
    "${BUNDLE_DIR}/BRIRs" \
    "${BUNDLE_DIR}/Dependencies" \
    "${BUNDLE_DIR}/Docs/guides" \
    "${BUNDLE_DIR}/Docs/standards" \
    "${BUNDLE_DIR}/Docs/reports"

echo "==> Copying AudioStage.app (preserving signatures & permissions)..."
ditto "${APP_SOURCE}" "${BUNDLE_DIR}/AudioStage.app"

echo "==> Copying and checking the approved rooms..."
mkdir -p "${BUNDLE_DIR}/BRIRs/Virtual"
while IFS= read -r line; do
    ditto "${BRIR_SOURCE_DIR}/${line:66}" "${BUNDLE_DIR}/BRIRs/${line:66}"
done < "${PROJECT_DIR}/Scripts/rooms.sha256"
(cd "${BUNDLE_DIR}/BRIRs" && shasum -a 256 -c "${PROJECT_DIR}/Scripts/rooms.sha256")

echo "==> Copying offline dependencies..."
ditto "${ZLEQ_COMPONENT}" "${BUNDLE_DIR}/Dependencies/ZL Equalizer 2.component"
echo "    Included ZL Equalizer 2.component (AU-only)"

echo "==> Copying complete offline documentation library..."
cp "${PROJECT_DIR}/README_CN.md" "${BUNDLE_DIR}/Docs/README_CN.md"
cp "${PROJECT_DIR}/README.md" "${BUNDLE_DIR}/Docs/README.md"
cp "${PROJECT_DIR}/LICENSE" "${BUNDLE_DIR}/Docs/LICENSE"
cp "${PROJECT_DIR}/docs/README.md" "${BUNDLE_DIR}/Docs/DOCS_INDEX.md"

for f in \
    COMPLETE_USER_GUIDE_CN.md \
    COMPLETE_USER_GUIDE.md \
    HEADPHONE_EQ_AI_PROMPT_GUIDE.md \
    HEADPHONE_AB_MATCHER_GUIDE.md; do
    [[ -f "${PROJECT_DIR}/docs/guides/${f}" ]] && cp "${PROJECT_DIR}/docs/guides/${f}" "${BUNDLE_DIR}/Docs/guides/${f}"
done

for f in \
    ACOUSTIC_CALIBRATION_AND_BRIR_STANDARD.md; do
    [[ -f "${PROJECT_DIR}/docs/standards/${f}" ]] && cp "${PROJECT_DIR}/docs/standards/${f}" "${BUNDLE_DIR}/Docs/standards/${f}"
done

for f in \
    STEP2_BRIR_BLIND_TEST_REPORT.md \
    PHASE1_HEADPHONE_CALIBRATION_LOG.md; do
    [[ -f "${PROJECT_DIR}/docs/reports/${f}" ]] && cp "${PROJECT_DIR}/docs/reports/${f}" "${BUNDLE_DIR}/Docs/reports/${f}"
done

cp "${PROJECT_DIR}/Resources/licenses/"*.txt "${BUNDLE_DIR}/Docs/"
ZLEQ_VERSION="$(plutil -extract CFBundleShortVersionString raw "${ZLEQ_COMPONENT}/Contents/Info.plist")"

cat > "${BUNDLE_DIR}/Docs/THIRD_PARTY_LICENSES.txt" << EOF
AudioStage Offline Bundle — Licenses & Third-Party Attributions
===============================================================

1. AudioStage
   - License: MIT License (see Docs/LICENSE)
   - Repository: https://github.com/formlesselephant/AudioStage

2. ZL Equalizer 2, version ${ZLEQ_VERSION} (Dependencies/ZL Equalizer 2.component)
   - Author: ZL Audio (Zutao Liu)
   - License: GNU Affero General Public License v3.0 (see Docs/AGPL-3.0.txt)
   - Source code of this version: https://github.com/ZL-Audio/ZLEqualizer/tree/${ZLEQ_VERSION}
   - Unmodified, separate from AudioStage and not linked with it.

3. Rooms (BRIRs/)
   - See Docs/ROOM_LICENSES.txt. Seven rooms are for non-commercial use only.

4. UpmixRT, commit ca5d08d (compiled into AudioStage.app)
   - Author: Axel Delafosse
   - License: MIT License (see Docs/UpmixRT.txt)
   - Source: https://github.com/sweetspotsoundsystem/upmix-rt
   - Modified: crossovers limited at low sample rates.

5. Moving Speakers direct responses (SADIE II, University of York)
   - Changes: AudioStage.app/Contents/Resources/MovableDSP/NOTICE.txt
   - License: Apache 2.0 (see Docs/Apache-2.0.txt)

BlackHole 16ch is not included. Download it from https://existential.audio/blackhole/
EOF

cat > "${BUNDLE_DIR}/离线安装说明.txt" << EOF
AudioStage v${VERSION} 离线完整版安装说明（Apple Silicon / macOS $(plutil -extract LSMinimumSystemVersion raw "${APP_SOURCE}/Contents/Info.plist")+）
========================================================================

本离线包无需访问 GitHub、无需 Homebrew、立体声功能全程零联网即可安装完毕，内含：
  1. AudioStage.app（v${VERSION} ad-hoc 签名，未公证）
  2. 12 个房间（BRIRs/，其中 Virtual/ 是三间虚拟房间）
  3. ZL Equalizer 2 AU 耳机均衡插件
     （不含 BlackHole 16ch：官方安装包不允许转发，需要 Atmos 时请到官网下载）
  4. 全套离线文档库（Docs/，含使用教程、耳机 EQ AI 制作指南、声学标准与盲测报告）

【第一步：运行一键离线安装脚本】
任选以下两种方式之一（推荐方式 B，零系统弹窗）：

  方式 A（图形化）：
    右键点击「安装 AudioStage.command」→ 选择「打开」→ 弹窗中点击「打开」。

  方式 B（终端拖入法，最稳妥）：
    打开「终端（Terminal）」，输入：
      bash 
    （注意 bash 后面有一个空格），然后把「安装 AudioStage.command」拖进终端窗口并按回车。

【第二步：按提示完成依赖安装】
  - 脚本会自动安装 AudioStage.app 并解除系统隔离属性、导入 12 个房间。
  - 随后会询问是否安装 ZL Equalizer 2（AU 插件，无需密码）。
  - 需要杜比全景声 7.1.4 时，请从 https://existential.audio/blackhole/ 下载安装 BlackHole 16ch，然后重启电脑。只听立体声不需要它。

【第三步：首次授权与上手】
  1. 戴上耳机，点击菜单栏 AudioStage 图标 → 点「Enable on This Device」。
  2. 在系统弹窗中允许「仅系统音频录制」权限（全程不需要麦克风权限）。
  3. 全量离线文档位于本目录下的 Docs/：
     - Docs/guides/COMPLETE_USER_GUIDE_CN.md        （完整使用教程）
     - Docs/guides/HEADPHONE_EQ_AI_PROMPT_GUIDE.md  （为任意耳机生成 B&K 5128 EQ 预设）
     - Docs/guides/HEADPHONE_AB_MATCHER_GUIDE.md    （双耳机实时 A/B 校准指南）
     - Docs/standards/ACOUSTIC_CALIBRATION_AND_BRIR_STANDARD.md （声学与 BRIR 标准）
EOF

cat > "${BUNDLE_DIR}/安装 AudioStage.command" << 'EOF'
#!/usr/bin/env bash
set -euo pipefail

BUNDLE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AUTO_YES=0

for arg in "$@"; do
    case "${arg}" in
        -y|--yes|--all)
            AUTO_YES=1
            ;;
        *)
            ;;
    esac
done

prompt_yes_no() {
    local prompt="$1"
    local default_ans="${2:-Y}"
    if [[ "${AUTO_YES}" -eq 1 ]]; then
        echo "${prompt} [自动选择: Y]"
        return 0
    fi
    local reply=""
    read -r -p "${prompt} " reply || reply=""
    if [[ -z "${reply}" ]]; then
        reply="${default_ans}"
    fi
    case "${reply}" in
        [Yy]|[Yy][Ee][Ss]) return 0 ;;
        *) return 1 ;;
    esac
}

echo "============================================================"
echo "  AudioStage 离线一键安装程序"
echo "============================================================"
echo ""

# 0. Pre-flight system checks
if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "错误：AudioStage 仅支持 macOS。" >&2
    exit 1
fi

ARCH="$(uname -m)"
if [[ "${ARCH}" != "arm64" ]]; then
    echo "错误：当前离线包面向 Apple Silicon (arm64) Mac，检测到架构为 ${ARCH}。" >&2
    exit 1
fi

MIN_OS="$(plutil -extract LSMinimumSystemVersion raw "${BUNDLE_DIR}/AudioStage.app/Contents/Info.plist")"
CURRENT_OS="$(sw_vers -productVersion)"
if ! awk -v actual="$CURRENT_OS" -v required="$MIN_OS" 'BEGIN {
    split(actual, a, /[.]/); split(required, b, /[.]/)
    for (i = 1; i <= 3; i++) if (a[i]+0 != b[i]+0) exit (a[i]+0 < b[i]+0)
}'; then
    echo "错误：AudioStage 需要 macOS ${MIN_OS} 或更高版本（当前为 ${CURRENT_OS}）。" >&2
    exit 1
fi

# 1. Install AudioStage.app
echo "[1/4] 安装 AudioStage.app 到 /Applications/ ..."
if pgrep -x "AudioStage" >/dev/null 2>&1; then
    echo "      检测到 AudioStage 正在运行，正在先优雅退出..."
    osascript -e 'tell application "AudioStage" to quit' >/dev/null 2>&1 || true
    sleep 1
    pkill -x "AudioStage" >/dev/null 2>&1 || true
fi

if [[ -w "/Applications" ]]; then
    rm -rf "/Applications/AudioStage.app"
    ditto "${BUNDLE_DIR}/AudioStage.app" "/Applications/AudioStage.app"
    xattr -dr com.apple.quarantine "/Applications/AudioStage.app" 2>/dev/null || true
else
    echo "      /Applications 需要管理员权限，请输入开机密码："
    sudo rm -rf "/Applications/AudioStage.app"
    sudo ditto "${BUNDLE_DIR}/AudioStage.app" "/Applications/AudioStage.app"
    sudo xattr -dr com.apple.quarantine "/Applications/AudioStage.app" 2>/dev/null || true
fi

codesign --verify --verbose=1 "/Applications/AudioStage.app" >/dev/null 2>&1 \
    && echo "      ✓ AudioStage.app 已安装并校验通过。" \
    || echo "      ⚠ AudioStage.app 已安装（若首次打开受阻，请在 系统设置 ▸ 隐私与安全性 中点击仍要打开）。"

# 2. Install the rooms (preserving Personal/)
echo ""
echo "[2/4] 导入房间..."
BRIR_DEST="${HOME}/Library/Application Support/AudioStage/BRIRs"
mkdir -p "${BRIR_DEST}/Personal"
ditto "${BUNDLE_DIR}/BRIRs" "${BRIR_DEST}"
COPIED_BRIRS="$(find "${BUNDLE_DIR}/BRIRs" -type f -name "*.wav" | wc -l | tr -d " ")"
echo "      ✓ 已导入 ${COPIED_BRIRS} 个房间（已保留 Personal/ 个人目录）。"

# 3. Optional: Install ZL Equalizer 2 (AU-only, user scope, zero sudo)
echo ""
echo "[3/4] 可选依赖：ZL Equalizer 2（Layer 2 耳机校准 AU 插件，无需密码）"
ZLEQ_SRC="${BUNDLE_DIR}/Dependencies/ZL Equalizer 2.component"
ZLEQ_SYS="/Library/Audio/Plug-Ins/Components/ZL Equalizer 2.component"
ZLEQ_USR="${HOME}/Library/Audio/Plug-Ins/Components/ZL Equalizer 2.component"

if [[ -d "${ZLEQ_SRC}" ]]; then
    if [[ -d "${ZLEQ_SYS}" || -d "${ZLEQ_USR}" ]]; then
        echo "      已检测到系统或用户目录中存在 ZL Equalizer 2.component。"
        if prompt_yes_no "      是否使用离线包版本覆盖安装到用户 AU 目录？[y/N]" "N"; then
            mkdir -p "${HOME}/Library/Audio/Plug-Ins/Components"
            rm -rf "${ZLEQ_USR}"
            ditto "${ZLEQ_SRC}" "${ZLEQ_USR}"
            xattr -dr com.apple.quarantine "${ZLEQ_USR}" 2>/dev/null || true
            killall -9 AudioComponentRegistrar 2>/dev/null || true
            echo "      ✓ 已覆盖安装 ZL Equalizer 2 (AU)。"
        else
            echo "      已跳过 ZL Equalizer 2。"
        fi
    else
        if prompt_yes_no "      是否安装 ZL Equalizer 2 (AU 插件)？[Y/n]" "Y"; then
            mkdir -p "${HOME}/Library/Audio/Plug-Ins/Components"
            ditto "${ZLEQ_SRC}" "${ZLEQ_USR}"
            xattr -dr com.apple.quarantine "${ZLEQ_USR}" 2>/dev/null || true
            killall -9 AudioComponentRegistrar 2>/dev/null || true
            sleep 1
            if auval -a 2>/dev/null | grep -qi "ZL Equalizer"; then
                echo "      ✓ ZL Equalizer 2 (AU) 安装并注册成功！"
            else
                echo "      ✓ ZL Equalizer 2 (AU) 已安装（AudioStage 启动时将自动加载）。"
            fi
        else
            echo "      已跳过 ZL Equalizer 2。"
        fi
    fi
fi

# 4. Optional: BlackHole 16ch, from its official page only
echo ""
echo "[4/4] 可选依赖：BlackHole 16ch（仅 Dolby Atmos 7.1.4 需要）"
if [[ -d "/Library/Audio/Plug-Ins/HAL/BlackHole16ch.driver" ]]; then
    echo "      ✓ 已安装 BlackHole 16ch。"
else
    echo "      请从官网下载安装，完成后重启一次 Mac：https://existential.audio/blackhole/"
    if [[ "${AUTO_YES}" -eq 0 ]] && prompt_yes_no "      现在打开官网吗？[y/N]" "N"; then
        open "https://existential.audio/blackhole/"
    fi
fi

echo ""
echo "============================================================"
echo "  安装完成！正在启动 AudioStage..."
echo "============================================================"
echo "  常用操作速查："
echo "  - 点击菜单栏三竖条图标 → Enable on This Device → 允许系统音频录制权限"
echo "  - 右键 / Option+左键 图标：一键 Bypass 干湿对比 | ⌘M 监控 | ⌘E 插件"
echo "  - 全套离线文档位于本离线包的 Docs/guides/COMPLETE_USER_GUIDE_CN.md"
echo ""

open "/Applications/AudioStage.app"
EOF

chmod +x "${BUNDLE_DIR}/安装 AudioStage.command"

echo "==> Creating ZIP archive: ${OUTPUT_ZIP}..."
rm -f "${OUTPUT_ZIP}"
ditto -c -k --sequesterRsrc --keepParent "${BUNDLE_DIR}" "${OUTPUT_ZIP}"

echo "==> Cleaning staging directory..."
rm -rf "${STAGE_ROOT}"

echo "==> Verifying archive & computing SHA-256..."
shasum -a 256 "${OUTPUT_ZIP}"
ls -lh "${OUTPUT_ZIP}"
echo "==> Done: ${OUTPUT_ZIP}"
