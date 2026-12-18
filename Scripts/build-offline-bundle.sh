#!/usr/bin/env bash
set -euo pipefail

# Build a self-contained offline macOS (arm64) bundle for AudioStage:
#   - AudioStage.app (signed arm64 Release)
#   - 9 production BRIR presets (excluding Personal/)
#   - Offline third-party dependencies:
#       * Official BlackHole16ch-*.pkg (preferred, auto-discovered from Homebrew Caskroom)
#         or fallback BlackHole16ch.driver
#       * ZL Equalizer 2.component (AU-only, arm64)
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

# Prefer official BlackHole 16ch .pkg installer (handles root:wheel + postinstall cleanly)
if [[ -n "${BLACKHOLE_PKG_SOURCE:-}" && -f "${BLACKHOLE_PKG_SOURCE}" ]]; then
    BH_PKG="${BLACKHOLE_PKG_SOURCE}"
else
    BH_PKG="$(find /opt/homebrew/Caskroom/blackhole-16ch /usr/local/Caskroom/blackhole-16ch -maxdepth 2 -type f -name 'BlackHole16ch*.pkg' 2>/dev/null | sort -V | tail -n 1 || true)"
fi
BH_DRIVER_FALLBACK="${BLACKHOLE_DRIVER_SOURCE:-/Library/Audio/Plug-Ins/HAL/BlackHole16ch.driver}"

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

if [[ -z "${BH_PKG}" && ! -d "${BH_DRIVER_FALLBACK}" ]]; then
    echo "Error: Neither BlackHole16ch*.pkg nor BlackHole16ch.driver was found." >&2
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

echo "==> Copying production BRIR presets (excluding Personal/)..."
BRIR_COUNT=0
while IFS= read -r -d '' wav_file; do
    ditto "${wav_file}" "${BUNDLE_DIR}/BRIRs/$(basename "${wav_file}")"
    BRIR_COUNT=$((BRIR_COUNT + 1))
done < <(find "${BRIR_SOURCE_DIR}" -maxdepth 1 -type f -name "*.wav" -print0 | sort -z)

if [[ "${BRIR_COUNT}" -eq 0 ]]; then
    echo "Error: No .wav BRIR presets found in ${BRIR_SOURCE_DIR}" >&2
    exit 1
fi
echo "    Copied ${BRIR_COUNT} BRIR presets."

echo "==> Copying offline dependencies..."
if [[ -n "${BH_PKG}" && -f "${BH_PKG}" ]]; then
    BH_BASENAME="$(basename "${BH_PKG}")"
    ditto "${BH_PKG}" "${BUNDLE_DIR}/Dependencies/${BH_BASENAME}"
    echo "    Included official BlackHole installer: ${BH_BASENAME}"
else
    ditto "${BH_DRIVER_FALLBACK}" "${BUNDLE_DIR}/Dependencies/BlackHole16ch.driver"
    echo "    Included BlackHole16ch.driver (fallback)"
fi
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
    ACOUSTIC_CALIBRATION_AND_BRIR_STANDARD.md \
    BRIR_PRODUCTION_SPEC.md; do
    [[ -f "${PROJECT_DIR}/docs/standards/${f}" ]] && cp "${PROJECT_DIR}/docs/standards/${f}" "${BUNDLE_DIR}/Docs/standards/${f}"
done

for f in \
    STEP2_BRIR_BLIND_TEST_REPORT.md \
    PHASE1_HEADPHONE_CALIBRATION_LOG.md; do
    [[ -f "${PROJECT_DIR}/docs/reports/${f}" ]] && cp "${PROJECT_DIR}/docs/reports/${f}" "${BUNDLE_DIR}/Docs/reports/${f}"
done

cat > "${BUNDLE_DIR}/Docs/THIRD_PARTY_LICENSES.txt" << 'EOF'
AudioStage Offline Bundle — Licenses & Third-Party Attributions
===============================================================

1. AudioStage
   - License: MIT License (see Docs/LICENSE)
   - Repository: https://github.com/formlesselephant/AudioStage

2. BlackHole 16ch (bundled independently in Dependencies/)
   - Author: Existential Audio Inc.
   - License: GNU General Public License v3.0 (GPL-3.0)
   - Source: https://github.com/ExistentialAudio/BlackHole
   - Note: Distributed as an unmodified, standalone official installer package
     for offline convenience (mere aggregation; not linked with AudioStage).

3. ZL Equalizer 2 (bundled independently in Dependencies/ZL Equalizer 2.component)
   - Author: ZL Audio (Zutao Liu)
   - License: GNU Affero General Public License v3.0 (AGPL-3.0)
   - Source: https://github.com/ZL-Audio/ZLEqualizer
   - Note: Distributed as an unmodified, standalone Audio Unit (.component) bundle
     for offline convenience (mere aggregation; not linked with AudioStage).

4. Production BRIR Presets (BRIRs/*.wav)
   Derived from open academic acoustic datasets under their respective research
   and Creative Commons / open-data terms:
   - Reference - Dry.wav: SADIE-II Database (University of York, D1_KU100)
   - Studio - Calypso.wav: TU Berlin (Audio Communication Group, Calypso KEMAR)
   - Studio - BBC.wav: BBC R&D (ITU-R BS.1116 Reference Listening Room)
   - Studio - WDR.wav & Hall - WDR.wav: TH Köln / WDR Broadcast Studios
   - Studio - Salford.wav: University of Salford (ITU-R BS.1116 Listening Room)
   - Cinema - ASH Focus / Hall / Wide.wav: ASH-IR-Dataset (ShanonPearce)
EOF

cat > "${BUNDLE_DIR}/离线安装说明.txt" << EOF
AudioStage v${VERSION} 离线完整版安装说明（Apple Silicon / macOS $(plutil -extract LSMinimumSystemVersion raw "${APP_SOURCE}/Contents/Info.plist")+）
========================================================================

本离线包无需访问 GitHub、无需 Homebrew、全程零联网即可安装完毕，内含：
  1. AudioStage.app（v${VERSION} 已签名正式版）
  2. 9 套正式 BRIR 空间预设（BRIRs/）
  3. 离线第三方依赖（官方 BlackHole 16ch 安装包 + ZL Equalizer 2 AU 耳机校准插件）
  4. 全套离线文档库（Docs/，含三层教程、耳机 EQ AI 制作指南、声学标准与盲测报告）

【第一步：运行一键离线安装脚本】
任选以下两种方式之一（推荐方式 B，零系统弹窗）：

  方式 A（图形化）：
    右键点击「安装 AudioStage.command」→ 选择「打开」→ 弹窗中点击「打开」。

  方式 B（终端拖入法，最稳妥）：
    打开「终端（Terminal）」，输入：
      bash 
    （注意 bash 后面有一个空格），然后把「安装 AudioStage.command」拖进终端窗口并按回车。

【第二步：按提示完成依赖安装】
  - 脚本会自动安装 AudioStage.app 并解除系统隔离属性、导入 9 套 BRIR 预设。
  - 随后会询问是否安装 ZL Equalizer 2（AU 插件，无需密码）和 BlackHole 16ch（Atmos 7.1.4 必需，调用官方 .pkg 安装包，仅此步需输入一次开机密码）。
  - 如果只听立体声且不需要杜比全景声 7.1.4，BlackHole 16ch 可以选 n 跳过；之后随时也可手动双击 Dependencies/ 下的 BlackHole16ch*.pkg 安装。

【第三步：首次授权与上手】
  1. 戴上耳机，点击菜单栏 AudioStage 图标 → 勾选「Enable on This Device」。
  2. 在系统弹窗中允许「仅系统音频录制」权限（全程不需要麦克风权限）。
  3. 全量离线文档位于本目录下的 Docs/：
     - Docs/guides/COMPLETE_USER_GUIDE_CN.md        （三层完整教程：原理 / 基础 / 全选项）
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
echo "  AudioStage 离线一键安装程序（零联网）"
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

# 2. Install 9 production BRIR presets (preserving Personal/)
echo ""
echo "[2/4] 导入 9 套正式 BRIR 房间预设..."
BRIR_DEST="${HOME}/Library/Application Support/AudioStage/BRIRs"
mkdir -p "${BRIR_DEST}/Personal"
COPIED_BRIRS=0
while IFS= read -r -d '' wav_file; do
    ditto "${wav_file}" "${BRIR_DEST}/$(basename "${wav_file}")"
    COPIED_BRIRS=$((COPIED_BRIRS + 1))
done < <(find "${BUNDLE_DIR}/BRIRs" -maxdepth 1 -type f -name "*.wav" -print0 | sort -z)
echo "      ✓ 已导入 ${COPIED_BRIRS} 套正式 BRIR 预设（已保留 Personal/ 个人目录）。"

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

# 4. Optional: Install BlackHole 16ch (prefer official .pkg via macOS installer)
echo ""
echo "[4/4] 可选依赖：BlackHole 16ch（原生 12 声道 Dolby Atmos 7.1.4 必需，需输入一次管理员密码）"
BH_PKG="$(find "${BUNDLE_DIR}/Dependencies" -maxdepth 1 -type f -name 'BlackHole16ch*.pkg' | head -n 1 || true)"
BH_DRV="${BUNDLE_DIR}/Dependencies/BlackHole16ch.driver"
BH_DEST="/Library/Audio/Plug-Ins/HAL/BlackHole16ch.driver"
BH_NEEDS_REBOOT=0

if [[ -n "${BH_PKG}" || -d "${BH_DRV}" ]]; then
    if [[ -d "${BH_DEST}" ]]; then
        echo "      ✓ 已检测到 BlackHole 16ch 驱动（${BH_DEST}），无需重复安装。"
    else
        if prompt_yes_no "      是否安装 BlackHole 16ch 虚拟驱动以启用 Atmos 7.1.4？[Y/n]" "Y"; then
            echo "      正在安装 BlackHole 16ch（输入开机密码时屏幕不显示字符，输完按回车即可）："
            if [[ -n "${BH_PKG}" && -f "${BH_PKG}" ]]; then
                xattr -d com.apple.quarantine "${BH_PKG}" 2>/dev/null || true
                sudo installer -pkg "${BH_PKG}" -target /
            else
                sudo mkdir -p "/Library/Audio/Plug-Ins/HAL"
                sudo rm -rf "${BH_DEST}"
                sudo ditto "${BH_DRV}" "${BH_DEST}"
                sudo chown -R root:wheel "${BH_DEST}"
                sudo chmod -R 755 "${BH_DEST}"
                sudo xattr -dr com.apple.quarantine "${BH_DEST}" 2>/dev/null || true
                sudo killall -9 coreaudiod 2>/dev/null || true
            fi
            sleep 2
            if system_profiler SPAudioDataType 2>/dev/null | grep -qi "BlackHole 16ch"; then
                echo "      ✓ BlackHole 16ch 已成功加载，无需重启即可使用 Atmos 7.1.4！"
            else
                BH_NEEDS_REBOOT=1
                echo "      ✓ BlackHole 16ch 已安装，请稍后重启一次 Mac 以完成驱动注册。"
            fi
        else
            echo "      已跳过 BlackHole 16ch（可照常使用零驱动 Stereo 模式）。"
        fi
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
if [[ "${BH_NEEDS_REBOOT}" -eq 1 ]]; then
    echo ""
    echo "  ⚠ 提示：请重启一次 Mac，重启后菜单 Source ▸ 中即可看到 Atmos 7.1.4。"
fi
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
