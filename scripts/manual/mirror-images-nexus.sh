#!/usr/bin/env bash
# mirror-images-nexus.sh - Salin image dari registry lama ke Nexus.
# Default DRY-RUN. Set MIRROR_APPLY=1 untuk menyalin.
# Sumber: assets/images.txt dan REGISTRY. Tujuan: NEXUS_REGISTRY.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
# shellcheck source=/dev/null
. "${PROJECT_DIR}/.env.permata"

SRC="${REGISTRY_SOURCE:-${REGISTRY_LEGACY:-$REGISTRY}}"
SRC_USER="${REGISTRY_SOURCE_USER:-${REGISTRY_LEGACY_USER:-$REGISTRY_USER}}"
SRC_PASS="${REGISTRY_SOURCE_PASS:-${REGISTRY_LEGACY_PASS:-$REGISTRY_PASS}}"
DST="${NEXUS_REGISTRY:?NEXUS_REGISTRY wajib diisi}"
PREFIX="${NEXUS_PATH_PREFIX:-}"
APPLY="${MIRROR_APPLY:-0}"
LIST="${PROJECT_DIR}/assets/images.txt"

command -v skopeo >/dev/null || { echo "GAGAL: skopeo tidak ada"; exit 1; }
[ -s "${LIST}" ] || { echo "GAGAL: ${LIST} tidak ada"; exit 1; }

while IFS= read -r IMG; do
  case "${IMG}" in ""|\#*) continue ;; esac
  REF="${IMG#docker.io/}"
  REF="${REF#library/}"
  DSTREF="${PREFIX}${REF}"
  echo "${SRC}/${REF} -> ${DST}/${DSTREF}"
  if [ "${APPLY}" = "1" ]; then
    skopeo copy --all --retry-times 2 --tls-verify=false \
      --src-creds "${SRC_USER}:${SRC_PASS}" \
      --dest-creds "${NEXUS_USER}:${NEXUS_PASS}" \
      "docker://${SRC}/${REF}" "docker://${DST}/${DSTREF}"
  fi
done < "${LIST}"

if [ "${APPLY}" != "1" ]; then
  echo "DRY-RUN. Jalankan dengan MIRROR_APPLY=1 untuk menyalin."
fi
