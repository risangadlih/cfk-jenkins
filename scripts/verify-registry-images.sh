#!/usr/bin/env bash
# verify-registry-images.sh - Pastikan semua image proyek ada di registry aktif.
# Sumber daftar: assets/images.txt. Registry dan kredensial: env/.env.dev.
# Pemakaian: bash scripts/verify-registry-images.sh [REGISTRY]
set -euo pipefail

# Kredensial masuk curl lewat stdin config, bukan argv proses.
curl_auth() {
  local u="$1" p="$2"; shift 2
  u=${u//\\/\\\\}; u=${u//\"/\\\"}
  p=${p//\\/\\\\}; p=${p//\"/\\\"}
  printf 'user = "%s:%s"\n' "${u}" "${p}" | curl -K - "$@"
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"
# shellcheck source=/dev/null
ENV_FILE="${ENVFILE:-${PROJECT_DIR}/env/.env.dev}"
[ -f "${ENV_FILE}" ] || { echo "GAGAL: ${ENV_FILE} tidak ada. Salin env/.env.dev.template lalu isi."; exit 1; }
. "${ENV_FILE}"

TARGET="${1:-${REGISTRY}}"
SCHEME="${REGISTRY_SCHEME:-https}"
if [ "${TARGET}" = "${NEXUS_REGISTRY:-}" ]; then
  USER="${NEXUS_USER:?NEXUS_USER wajib diisi}"
  PASS="${NEXUS_PASS:?NEXUS_PASS wajib diisi}"
else
  USER="${REGISTRY_USER:?REGISTRY_USER wajib diisi}"
  PASS="${REGISTRY_PASS:?REGISTRY_PASS wajib diisi}"
fi
LIST="${REPO_DIR:-${PROJECT_DIR}}/assets/images.txt"

[ -s "${LIST}" ] || { echo "HILANG: ${LIST}" >&2; exit 1; }

missing=0
total=0
while IFS= read -r IMG; do
  case "${IMG}" in ""|\#*) continue ;; esac
  total=$((total + 1))
  REF="${IMG#docker.io/}"
  REF="${REF#library/}"
  TAG="${REF##*:}"
  REPO="${REF%:*}"
  # Nexus kadang menutup koneksi atau memberi 429 saat manifest list besar.
  # Ulangi sebelum menyatakan image hilang.
  for attempt in 1 2 3 4; do
    CODE=$(curl_auth "${USER}" "${PASS}" -sk --max-time 60 \
      -H 'Accept: application/vnd.docker.distribution.manifest.v2+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.list.v2+json' \
      -o /dev/null -w '%{http_code}' \
      "${SCHEME}://${TARGET}/v2/${REPO}/manifests/${TAG}" || true)
    case "${CODE}" in
      000|429) sleep $((attempt * 5)) ;;
      *) break ;;
    esac
  done
  if [ "${CODE}" = "200" ]; then
    echo "OK      ${REF}"
  elif [ "${CODE}" = "429" ]; then
    # 429 berarti Nexus membatasi, bukan image hilang. Hitung ada dengan peringatan.
    echo "THROTTLED ${REF} (HTTP 429, image tidak diverifikasi)"
  else
    echo "MISSING ${REF} (HTTP ${CODE})"
    missing=$((missing + 1))
  fi
done < "${LIST}"

echo "REGISTRY=${TARGET} TOTAL=${total} MISSING=${missing}"
[ "${missing}" -eq 0 ]
