#!/usr/bin/env bash
set -euo pipefail

# AudioStage optional runtime dependencies installer (macOS):
#   1. BlackHole 16ch (virtual 7.1.4 loopback driver via Homebrew Cask)
#   2. ZL Equalizer 2 — Audio Unit (.component) ONLY (no VST3 / Standalone / CLAP)
#
# Usage:
#   ./Scripts/install-deps.sh                  # Install both (skip if already installed)
#   ./Scripts/install-deps.sh --zleq-only      # Install ZL Equalizer 2 AU only
#   ./Scripts/install-deps.sh --blackhole-only # Install BlackHole 16ch only
#   ./Scripts/install-deps.sh --user           # Install AU to ~/Library/Audio/Plug-Ins/Components (no sudo)
#   ./Scripts/install-deps.sh --force          # Reinstall / upgrade even if already present

INSTALL_BLACKHOLE=1
INSTALL_ZLEQ=1
USER_SCOPE=0
FORCE=0

for arg in "$@"; do
    case "${arg}" in
        --blackhole-only)
            INSTALL_BLACKHOLE=1
            INSTALL_ZLEQ=0
            ;;
        --zleq-only)
            INSTALL_BLACKHOLE=0
            INSTALL_ZLEQ=1
            ;;
        --user)
            USER_SCOPE=1
            ;;
        --force)
            FORCE=1
            ;;
        -h|--help)
            sed -n '3,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *)
            echo "Unknown option: ${arg}" >&2
            echo "Run with --help for usage." >&2
            exit 1
            ;;
    esac
done

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "Error: AudioStage dependencies are macOS-only." >&2
    exit 1
fi

ARCH="$(uname -m)"
if [[ "${ARCH}" == "arm64" ]]; then
    ZLEQ_ARCH_PATTERN="macOS-arm64.dmg"
else
    ZLEQ_ARCH_PATTERN="macOS-x86-64.dmg"
fi

if [[ "${USER_SCOPE}" -eq 1 ]]; then
    AU_DEST_DIR="${HOME}/Library/Audio/Plug-Ins/Components"
else
    AU_DEST_DIR="/Library/Audio/Plug-Ins/Components"
fi

install_blackhole() {
    local driver_path="/Library/Audio/Plug-Ins/HAL/BlackHole16ch.driver"
    if [[ -d "${driver_path}" && "${FORCE}" -eq 0 ]]; then
        echo "==> BlackHole 16ch already installed at ${driver_path} (use --force to reinstall)."
        return 0
    fi

    if ! command -v brew >/dev/null 2>&1; then
        echo "Warning: Homebrew is not installed; skipping BlackHole 16ch." >&2
        echo "         Install Homebrew and run: brew install --cask blackhole-16ch" >&2
        echo "         Or download the official BlackHole 16ch installer from Existential Audio." >&2
        return 1
    fi

    echo "==> Installing BlackHole 16ch via Homebrew Cask..."
    if [[ "${FORCE}" -eq 1 ]]; then
        brew reinstall --cask blackhole-16ch
    else
        brew install --cask blackhole-16ch
    fi
    echo "==> BlackHole 16ch installed."
}

download_latest_zleq_dmg() {
    local dest_dir="$1"
    local dest_dmg="$2"
    local releases_page="https://github.com/ZL-Audio/ZLEqualizer/releases"

    if command -v gh >/dev/null 2>&1; then
        echo "==> Downloading latest ZL Equalizer 2 (*${ZLEQ_ARCH_PATTERN}) via gh CLI..."
        if gh release download --repo ZL-Audio/ZLEqualizer --pattern "*${ZLEQ_ARCH_PATTERN}" --dir "${dest_dir}" --clobber; then
            local downloaded
            downloaded="$(find "${dest_dir}" -maxdepth 1 -name "*${ZLEQ_ARCH_PATTERN}" -print -quit)"
            if [[ -n "${downloaded}" ]]; then
                mv -f "${downloaded}" "${dest_dmg}"
                return 0
            fi
        fi
    fi

    echo "==> Resolving latest ZL Equalizer 2 release from ${releases_page}..."
    local tag dmg_path
    tag="$(
        curl -fsSLI "${releases_page}/latest" \
        | awk -F'/tag/' 'tolower($0) ~ /^location:/ {gsub(/\r/, "", $2); print $2; exit}'
    )"

    if [[ -z "${tag}" ]]; then
        echo "Error: failed to resolve latest release tag from ${releases_page}." >&2
        return 1
    fi

    dmg_path="$(
        curl -fsSL "${releases_page}/expanded_assets/${tag}" \
        | python3 -c '
import re, sys
pattern = re.escape(sys.argv[1])
html = sys.stdin.read()
m = re.search(r"href=\"(/ZL-Audio/ZLEqualizer/releases/download/[^\"]*" + pattern + r")\"", html)
if m:
    print(m.group(1))
' "${ZLEQ_ARCH_PATTERN}"
    )"

    if [[ -z "${dmg_path}" ]]; then
        echo "Error: could not find macOS DMG matching *${ZLEQ_ARCH_PATTERN} in release ${tag}." >&2
        echo "       Download manually from: ${releases_page}" >&2
        return 1
    fi

    echo "==> Downloading $(basename "${dmg_path}") (${tag})..."
    curl -fL --progress-bar "https://github.com${dmg_path}" -o "${dest_dmg}"
}

install_zleq_au() {
    local existing_sys="/Library/Audio/Plug-Ins/Components/ZL Equalizer 2.component"
    local existing_usr="${HOME}/Library/Audio/Plug-Ins/Components/ZL Equalizer 2.component"
    if [[ "${FORCE}" -eq 0 && ( -d "${existing_sys}" || -d "${existing_usr}" ) ]]; then
        echo "==> ZL Equalizer 2 (AU) already installed (use --force to upgrade/reinstall)."
        return 0
    fi

    local work_dir mount_dir expand_dir dmg_file pkg_file component_src
    work_dir="$(mktemp -d "${TMPDIR:-/tmp}/audiostage-zleq.XXXXXX")"
    mount_dir="${work_dir}/mnt"
    expand_dir="${work_dir}/pkg_expanded"
    dmg_file="${work_dir}/zleq.dmg"
    mkdir -p "${mount_dir}"

    cleanup() {
        if mount | grep -q "${mount_dir}"; then
            hdiutil detach "${mount_dir}" -quiet -force || true
        fi
        rm -rf "${work_dir}"
    }
    trap cleanup RETURN

    download_latest_zleq_dmg "${work_dir}" "${dmg_file}"

    echo "==> Mounting DMG and extracting Audio Unit (.component) ONLY..."
    hdiutil attach "${dmg_file}" -nobrowse -readonly -mountpoint "${mount_dir}" -quiet

    pkg_file="$(find "${mount_dir}" -maxdepth 2 -name "*.pkg" -print -quit)"
    if [[ -n "${pkg_file}" ]]; then
        pkgutil --expand-full "${pkg_file}" "${expand_dir}"
        component_src="$(find "${expand_dir}" -type d -name "*.component" -print -quit)"
    else
        component_src="$(find "${mount_dir}" -type d -name "*.component" -print -quit)"
    fi

    if [[ -z "${component_src}" || ! -d "${component_src}" ]]; then
        echo "Error: Audio Unit (.component) bundle not found inside downloaded release." >&2
        return 1
    fi

    local comp_name target_path
    comp_name="$(basename "${component_src}")"
    target_path="${AU_DEST_DIR}/${comp_name}"

    echo "==> Installing ${comp_name} -> ${AU_DEST_DIR} (AU only; skipping VST3/Standalone)..."
    if [[ "${USER_SCOPE}" -eq 1 ]]; then
        mkdir -p "${AU_DEST_DIR}"
        rm -rf "${target_path}"
        ditto "${component_src}" "${target_path}"
        xattr -dr com.apple.quarantine "${target_path}" 2>/dev/null || true
    else
        sudo mkdir -p "${AU_DEST_DIR}"
        sudo rm -rf "${target_path}"
        sudo ditto "${component_src}" "${target_path}"
        sudo xattr -dr com.apple.quarantine "${target_path}" 2>/dev/null || true
    fi

    # Refresh macOS Audio Unit cache so AudioStage detects the plugin immediately
    killall -9 AudioComponentRegistrar 2>/dev/null || true

    echo "==> Installed AU plugin: ${target_path}"
}

if [[ "${INSTALL_BLACKHOLE}" -eq 1 ]]; then
    install_blackhole
fi

if [[ "${INSTALL_ZLEQ}" -eq 1 ]]; then
    install_zleq_au
fi

echo "==> All requested AudioStage dependencies are ready."
