#!/usr/bin/env bash
# seed-nexus-pvc.sh - Verifikasi artefak di Nexus lalu salin ke PVC.
# Dijalankan job bootstrap confluent-dev-bootstrap sebelum tujuh job pipeline.
# Kredensial Nexus masuk lewat env NEXUS_UPLOAD_USER/NEXUS_UPLOAD_PASS dan netrc 0600.
set -euo pipefail

PROJECT_DIR="${PROJECT_DIR:-/opt/confluent-permata}"
REPO_DIR="${REPO_DIR:-$(pwd)}"
NEXUS_URL="${NEXUS_URL:-}"
: "${NEXUS_URL:?NEXUS_URL wajib diisi}"

if [ -z "${NEXUS_UPLOAD_USER:-}" ] || [ -z "${NEXUS_UPLOAD_PASS:-}" ]; then
  echo "GAGAL SEED: credential Jenkins nexus-uploader tidak tersedia"
  exit 1
fi

umask 077
WORK=$(mktemp -d)
NETRC="${WORK}/nexus.netrc"
cleanup() { rm -rf "${WORK}"; }
trap cleanup EXIT

NEXUS_HOST=$(printf '%s' "${NEXUS_URL}" | sed -E 's#^https?://##; s#/.*$##; s#:.*$##')
printf 'machine %s\nlogin %s\npassword %s\n' "${NEXUS_HOST}" "${NEXUS_UPLOAD_USER}" "${NEXUS_UPLOAD_PASS}" > "${NETRC}"
chmod 600 "${NETRC}"
AUTH=(--netrc --netrc-file "${NETRC}" -sS --max-time 600)

want_hash() {
  local manifest="$1" name="$2" want
  [ -f "${manifest}" ] || { echo "GAGAL SEED: manifest ${manifest} tidak ada"; exit 1; }
  want=$(awk -v n="${name}" '$2==n{print $1}' "${manifest}")
  [ -n "${want}" ] || { echo "GAGAL SEED: ${name} tidak ada di ${manifest}"; exit 1; }
  printf '%s\n' "${want}"
}

check_repos() {
  local repos code
  repos=$(curl "${AUTH[@]}" -fsSL "${NEXUS_URL}/service/rest/v1/repositories") || {
    echo "GAGAL SEED: daftar repo Nexus tidak bisa dibaca"; exit 1; }
  for R in raw-hosted helm-hosted; do
    printf '%s' "${repos}" | grep -qE "\"name\"[[:space:]]*:[[:space:]]*\"${R}\"" || {
      echo "GAGAL SEED: repo ${R} tidak ada di Nexus; minta tim platform membuat repo hosted"; exit 1; }
  done
  code=$(curl "${AUTH[@]}" -o /dev/null -w '%{http_code}' "${NEXUS_URL}/repository/helm-hosted/index.yaml")
  case "${code}" in
    200|404) ;;
    401|403) echo "GAGAL SEED: credential nexus-uploader ditolak saat gate repo (HTTP ${code})"; exit 1 ;;
    *) echo "GAGAL SEED: gate repo helm-hosted HTTP ${code}"; exit 1 ;;
  esac
}

nexus_url() {
  local mode="$1" dir="$2" filename="$3"
  case "${mode}" in
    raw) printf '%s/repository/raw-hosted/%s/%s' "${NEXUS_URL}" "${dir}" "${filename}" ;;
    helm) printf '%s/repository/helm-hosted/%s' "${NEXUS_URL}" "${filename}" ;;
    *) echo "GAGAL SEED: mode ${mode} tidak dikenal"; exit 1 ;;
  esac
}

seed_one() {
  local mode="$1" dir="$2" filename="$3" destrel="$4" manifest="$5"
  local want got nexus_file dest_remote
  want=$(want_hash "${REPO_DIR}/${manifest}" "${filename}")
  mkdir -p "${WORK}/dl"
  nexus_file="${WORK}/dl/nexus-${filename}"
  dest_remote=$(nexus_url "${mode}" "${dir}" "${filename}")

  if ! curl "${AUTH[@]}" -fsSL -o "${nexus_file}" "${dest_remote}" 2>/dev/null; then
    echo "GAGAL SEED: artefak ${filename} belum ada di Nexus (${dest_remote})."
    echo "Unggah lewat Nexus UI https://lb-svr.playground.id:8443/#browse/upload ke ${mode} ${dir}, lalu ulangi job confluent-dev-bootstrap."
    exit 1
  fi
  got=$(sha256sum "${nexus_file}" | awk '{print $1}')
  [ "${got}" = "${want}" ] || {
    echo "GAGAL SEED: checksum ${filename} di Nexus tidak cocok (${got} != ${want})."
    echo "Unggah ulang artefak yang benar lewat Nexus UI ke ${dest_remote}, lalu ulangi job confluent-dev-bootstrap."
    exit 1
  }

  mkdir -p "$(dirname "${PROJECT_DIR}/${destrel}")"
  case "${destrel}" in
    *tools/bin/*|*tools/helm3/*) install -m 755 "${nexus_file}" "${PROJECT_DIR}/${destrel}" ;;
    *) install -m 644 "${nexus_file}" "${PROJECT_DIR}/${destrel}" ;;
  esac
  echo "SEED-OK: ${filename} -> ${dest_remote} -> ${PROJECT_DIR}/${destrel}"
}

check_repos

# Format: mode|direktori Nexus|filename|tujuan PVC|manifest
ITEMS=(
  "raw|tools|kubectl|assets/tools/bin/kubectl|assets/tools.sha256"
  "raw|tools|jq|assets/tools/bin/jq|assets/tools.sha256"
  "raw|tools|envsubst|assets/tools/bin/envsubst|assets/tools.sha256"
  "raw|tools/helm3|helm|assets/tools/helm3/helm|assets/helm3.sha256"
  "helm|.|traefik-41.7.1.tgz|assets/charts/traefik-41.7.1.tgz|assets/charts.sha256"
  "helm|.|confluent-for-kubernetes-0.1718.99.tgz|assets/charts/confluent-for-kubernetes-0.1718.99.tgz|assets/charts.sha256"
  "raw|connectors|confluentinc-kafka-connect-datagen-0.7.4.zip|assets/plugins/confluentinc-kafka-connect-datagen-0.7.4.zip|assets/plugins/SHA256SUMS-connectors.txt"
  "raw|connectors|confluentinc-kafka-connect-http-source-1.0.7.zip|assets/plugins/confluentinc-kafka-connect-http-source-1.0.7.zip|assets/plugins/SHA256SUMS-connectors.txt"
  "raw|connectors|confluentinc-kafka-connect-jdbc-10.9.10.zip|assets/plugins/confluentinc-kafka-connect-jdbc-10.9.10.zip|assets/plugins/SHA256SUMS-connectors.txt"
  "raw|connectors|confluentinc-kafka-connect-s3-12.1.16.zip|assets/plugins/confluentinc-kafka-connect-s3-12.1.16.zip|assets/plugins/SHA256SUMS-connectors.txt"
  "raw|connectors|confluentinc-kafka-connect-spooldir-2.0.72.zip|assets/plugins/confluentinc-kafka-connect-spooldir-2.0.72.zip|assets/plugins/SHA256SUMS-connectors.txt"
  "raw|connectors|confluentinc-kafka-connect-syslog-1.5.19.zip|assets/plugins/confluentinc-kafka-connect-syslog-1.5.19.zip|assets/plugins/SHA256SUMS-connectors.txt"
  "raw|connectors|splunk-kafka-connect-splunk-2.3.0.zip|assets/plugins/splunk-kafka-connect-splunk-2.3.0.zip|assets/plugins/SHA256SUMS-connectors.txt"
)

for item in "${ITEMS[@]}"; do
  IFS='|' read -r mode dir filename destrel manifest <<< "${item}"
  seed_one "${mode}" "${dir}" "${filename}" "${destrel}" "${manifest}"
done

mkdir -p "${PROJECT_DIR}/assets/plugins"
install -m 644 "${REPO_DIR}/assets/plugins/SHA256SUMS-connectors.txt" "${PROJECT_DIR}/assets/plugins/SHA256SUMS-connectors.txt"
echo "SEED-OK: 3 tool, 2 chart, 7 plugin connector siap di Nexus dan ${PROJECT_DIR}/assets"
