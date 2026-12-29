#!/usr/bin/env bash
set -euo pipefail
# Builds AudioStage-BRIR-Presets-vX.Y.Z.zip from the approved rooms in Scripts/rooms.sha256.
# Usage: Scripts/build-room-pack.sh [output directory]     BRIR_SOURCE_DIR overrides the source.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE="${BRIR_SOURCE_DIR:-${HOME}/Library/Application Support/AudioStage/BRIRs}"
OUT="${1:-${ROOT}/build/releases}"
VERSION="$(plutil -extract CFBundleShortVersionString raw "${ROOT}/Resources/Info.plist")"
NAME="AudioStage-BRIR-Presets-v${VERSION}"
ZIP="${OUT}/${NAME}.zip"
[[ ! -e "${ZIP}" ]] || { echo "Error: ${ZIP} already exists." >&2; exit 1; }

STAGE="$(mktemp -d "${TMPDIR:-/tmp}/audiostage-rooms.XXXXXX")"
trap 'rm -rf "${STAGE}"' EXIT
BRIRS="${STAGE}/${NAME}/BRIRs"
mkdir -p "${BRIRS}/Virtual" "${OUT}"
while IFS= read -r line; do
    file="${line:66}"
    cp "${SOURCE}/${file}" "${BRIRS}/${file}"
done < "${ROOT}/Scripts/rooms.sha256"
(cd "${BRIRS}" && shasum -a 256 -c "${ROOT}/Scripts/rooms.sha256")
cp "${ROOT}/Resources/licenses/ROOM_LICENSES.txt" "${ROOT}/Resources/licenses/Apache-2.0.txt" "${STAGE}/${NAME}/"
cat > "${STAGE}/${NAME}/README.txt" <<'TXT'
In AudioStage, open Settings > Open Rooms Folder.
Copy everything inside "BRIRs" there. Keep the "Virtual" folder as it is.

在 AudioStage 里打开 Settings > Open Rooms Folder，把 BRIRs 文件夹里的全部内容复制进去。
Virtual 子文件夹请原样保留。
TXT
ditto -c -k --norsrc --keepParent "${STAGE}/${NAME}" "${ZIP}"
shasum -a 256 "${ZIP}"
