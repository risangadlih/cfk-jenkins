#!/usr/bin/env bash
# verify-pvc-tools.sh - Wajibkan semua tool pipeline berasal dari PVC confluent-project.
# Tool tidak boleh diambil dari image agent atau diunduh saat job berjalan.
set -euo pipefail

PROJECT_DIR="${PROJECT_DIR:-/opt/confluent-permata}"
REPO_DIR="${REPO_DIR:-$(pwd)}"
BIN="${PROJECT_DIR}/assets/tools/bin"
LIB="${PROJECT_DIR}/assets/tools/lib"
HELM_DIR="${PROJECT_DIR}/assets/tools/helm"
MANIFEST="${REPO_DIR}/assets/tools.sha256"
HELM_MANIFEST="${REPO_DIR}/assets/helm.sha256"

export PATH="${BIN}:${HELM_DIR}:${PATH}"
export LD_LIBRARY_PATH="${LIB}${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}"

[ -f "${MANIFEST}" ] || { echo "GAGAL TOOLS: manifest ${MANIFEST} tidak ada"; exit 1; }
[ -f "${HELM_MANIFEST}" ] || { echo "GAGAL TOOLS: manifest ${HELM_MANIFEST} tidak ada"; exit 1; }

want_hash() {
  local manifest="$1" name="$2" want
  want=$(awk -v n="${name}" '$2==n{print $1}' "${manifest}")
  [ -n "${want}" ] || { echo "GAGAL TOOLS: ${name} tidak ada di manifest ${manifest}"; exit 1; }
  printf '%s\n' "${want}"
}

check_file() {
  local path="$1" name="$2" want="$3" mode="$4" got
  [ -s "${path}" ] || { echo "GAGAL TOOLS: ${name} tidak ada atau kosong di ${path}"; exit 1; }
  got=$(sha256sum "${path}" | awk '{print $1}')
  [ "${got}" = "${want}" ] || {
    echo "GAGAL TOOLS: checksum ${name} tidak cocok (${got} != ${want})"
    exit 1
  }
  case "${mode}" in
    exec) [ -x "${path}" ] || { echo "GAGAL TOOLS: ${name} tidak executable"; exit 1; } ;;
    lib) [ -r "${path}" ] || { echo "GAGAL TOOLS: ${name} tidak terbaca"; exit 1; } ;;
  esac
}

for F in kubectl jq envsubst unzip; do
  check_file "${BIN}/${F}" "${F}" "$(want_hash "${MANIFEST}" "${F}")" exec
done
for F in libjq.so.1 libonig.so.5; do
  check_file "${LIB}/${F}" "${F}" "$(want_hash "${MANIFEST}" "${F}")" lib
done
check_file "${HELM_DIR}/helm" helm "$(want_hash "${HELM_MANIFEST}" helm)" exec

for T in kubectl helm jq envsubst unzip; do
  RESOLVED=$(command -v "${T}" || true)
  case "${RESOLVED}" in
    "${BIN}/${T}"|"${HELM_DIR}/${T}") ;;
    *) echo "GAGAL TOOLS: ${T} tidak diambil dari PVC (${RESOLVED:-tidak ditemukan})"; exit 1 ;;
  esac
done

"${BIN}/kubectl" version --client=true -o json 2>/dev/null | grep -q clientVersion || {
  echo "GAGAL TOOLS: kubectl di PVC tidak bisa dijalankan"
  exit 1
}
KUBECTL_V=$("${BIN}/kubectl" version --client=true -o json 2>/dev/null | "${BIN}/jq" -r '.clientVersion.gitVersion')
HELM_V=$("${HELM_DIR}/helm" version --short 2>/dev/null) || {
  echo "GAGAL TOOLS: helm di PVC tidak bisa dijalankan"
  exit 1
}
HELM_MAJOR=$(printf '%s' "${HELM_V}" | sed -E 's/^v([0-9]+).*/\1/')
[ "${HELM_MAJOR:-0}" -ge 3 ] 2>/dev/null || { echo "GAGAL TOOLS: helm harus versi minimal 3.x, terbaca ${HELM_V}"; exit 1; }
"${BIN}/jq" --version >/dev/null 2>&1 || { echo "GAGAL TOOLS: jq di PVC tidak bisa dijalankan"; exit 1; }
"${BIN}/envsubst" --version >/dev/null 2>&1 || { echo "GAGAL TOOLS: envsubst di PVC tidak bisa dijalankan"; exit 1; }
"${BIN}/unzip" -v >/dev/null 2>&1 || { echo "GAGAL TOOLS: unzip di PVC tidak bisa dijalankan"; exit 1; }

echo "TOOLS-OK: kubectl ${KUBECTL_V}, helm ${HELM_V}, jq, envsubst, unzip, libjq, libonig dari ${PROJECT_DIR}/assets/tools"
