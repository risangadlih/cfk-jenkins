#!/usr/bin/env bash
# seed-nexus-pvc.sh - Unduh, verifikasi, unggah ke Nexus, unduh ulang, lalu isi PVC.
# Dijalankan job bootstrap dev-seed sebelum sembilan job pipeline.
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
AUTH=()
cleanup() {
  rm -rf "${WORK}"
}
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
    echo "GAGAL SEED: daftar repo Nexus tidak bisa dibaca"
    exit 1
  }
  for R in raw-hosted helm-hosted; do
    printf '%s' "${repos}" | grep -qE "\"name\"[[:space:]]*:[[:space:]]*\"${R}\"" || {
      echo "GAGAL SEED: repo ${R} tidak ada di Nexus; minta tim platform membuat repo hosted"
      exit 1
    }
  done
  # helm-hosted butuh auth; 200 atau 404 berarti credential diterima, 401/403 ditolak.
  code=$(curl "${AUTH[@]}" -o /dev/null -w '%{http_code}' "${NEXUS_URL}/repository/helm-hosted/index.yaml")
  case "${code}" in
    200|404) ;;
    401|403)
      echo "GAGAL SEED: credential nexus-uploader ditolak saat gate repo (HTTP ${code})"
      exit 1
      ;;
    *)
      echo "GAGAL SEED: gate repo helm-hosted HTTP ${code}"
      exit 1
      ;;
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

upload_asset() {
  local mode="$1" dir="$2" file="$3" filename="$4" resp code
  resp="${WORK}/upload-resp"
  if [ "${mode}" = "raw" ]; then
    code=$(curl "${AUTH[@]}" -o "${resp}" -w '%{http_code}' -X POST \
      "${NEXUS_URL}/service/rest/v1/components?repository=raw-hosted" \
      -F "raw.directory=${dir}" \
      -F "raw.asset1=@${file}" \
      -F "raw.asset1.filename=${filename}")
  else
    code=$(curl "${AUTH[@]}" -o "${resp}" -w '%{http_code}' -X POST \
      "${NEXUS_URL}/service/rest/v1/components?repository=helm-hosted" \
      -F "helm.asset=@${file}")
  fi
  case "${code}" in
    2*) ;;
    401|403)
      echo "GAGAL SEED: credential nexus-uploader tidak boleh menulis ke ${mode} ${dir}/${filename} (HTTP ${code}); periksa privilege nx-component-upload dan nx-repository-view-*-*-edit"
      exit 1
      ;;
    *)
      echo "GAGAL SEED: upload ${mode} ${dir}/${filename} HTTP ${code}"
      cat "${resp}" 2>/dev/null || true
      if [ "${mode}" = "helm" ]; then
        echo "FALLBACK SEED: unggah ${filename} sekali lewat Nexus UI helm-hosted atau helm CLI, lalu ulangi job dev-seed."
      fi
      exit 1
      ;;
  esac
}

seed_one() {
  local mode="$1" dir="$2" filename="$3" destrel="$4" manifest="$5" src="$6" archive="$7"
  local want got src_file nexus_file dest_remote
  want=$(want_hash "${REPO_DIR}/${manifest}" "${filename}")
  mkdir -p "${WORK}/dl"
  nexus_file="${WORK}/dl/nexus-${filename}"
  dest_remote=$(nexus_url "${mode}" "${dir}" "${filename}")

  got=""
  if curl "${AUTH[@]}" -fsSL -o "${nexus_file}" "${dest_remote}" 2>/dev/null; then
    got=$(sha256sum "${nexus_file}" | awk '{print $1}')
  fi
  if [ "${got}" != "${want}" ]; then
    src_file="${WORK}/dl/src-${filename}"
    if ! curl "${AUTH[@]}" -fsSL -o "${src_file}" "${src}" 2>/dev/null; then
      echo "GAGAL SEED: sumber ${filename} tidak bisa diunduh dari ${src}"
      echo "FALLBACK SEED: unggah ${filename} sekali lewat Nexus UI ke ${dest_remote}, lalu ulangi job dev-seed."
      exit 1
    fi
    case "${archive}" in
      helm-tgz)
        tar -xzf "${src_file}" -C "${WORK}/dl" linux-amd64/helm
        src_file="${WORK}/dl/linux-amd64/helm"
        ;;
      deb-envsubst)
        rm -rf "${WORK}/deb-root" "${WORK}/deb-ar"
        mkdir -p "${WORK}/deb-root"
        if command -v dpkg-deb >/dev/null 2>&1; then
          dpkg-deb -x "${src_file}" "${WORK}/deb-root"
        else
          mkdir -p "${WORK}/deb-ar"
          ( cd "${WORK}/deb-ar" && ar x "${src_file}" )
          tar -xf "${WORK}/deb-ar"/data.tar.* -C "${WORK}/deb-root"
        fi
        src_file="${WORK}/deb-root/usr/bin/envsubst"
        ;;
    esac
    got=$(sha256sum "${src_file}" | awk '{print $1}')
    [ "${got}" = "${want}" ] || {
      echo "GAGAL SEED: checksum sumber ${filename} tidak cocok (${got} != ${want})"
      exit 1
    }
    upload_asset "${mode}" "${dir}" "${src_file}" "${filename}"
  fi

  # Wajib unduh ulang dari Nexus dan cocokkan checksum sebelum menyentuh PVC.
  curl "${AUTH[@]}" -fsSL -o "${nexus_file}" "${dest_remote}"
  got=$(sha256sum "${nexus_file}" | awk '{print $1}')
  [ "${got}" = "${want}" ] || {
    echo "GAGAL SEED: checksum unduhan ulang ${filename} tidak cocok (${got} != ${want})"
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

# Format: mode|raw directory|filename|tujuan PVC|manifest|sumber|archive
ITEMS=(
  "raw|tools|kubectl|assets/tools/bin/kubectl|assets/tools.sha256|https://dl.k8s.io/release/v1.31.4/bin/linux/amd64/kubectl|none"
  "raw|tools|jq|assets/tools/bin/jq|assets/tools.sha256|https://github.com/jqlang/jq/releases/download/jq-1.7.1/jq-linux-amd64|none"
  "raw|tools|envsubst|assets/tools/bin/envsubst|assets/tools.sha256|https://deb.debian.org/debian/pool/main/g/gettext/gettext-base_0.23.1-2_amd64.deb|deb-envsubst"
  "raw|tools/helm3|helm|assets/tools/helm3/helm|assets/helm3.sha256|https://get.helm.sh/helm-v3.18.4-linux-amd64.tar.gz|helm-tgz"
  "helm|.|traefik-41.7.1.tgz|assets/charts/traefik-41.7.1.tgz|assets/charts.sha256|https://traefik.github.io/charts/traefik/traefik-41.7.1.tgz|none"
  "helm|.|confluent-for-kubernetes-0.1718.99.tgz|assets/charts/confluent-for-kubernetes-0.1718.99.tgz|assets/charts.sha256|https://packages.confluent.io/helm/confluent-for-kubernetes-0.1718.99.tgz|none"
  "helm|.|prometheus-31.0.2.tgz|assets/charts/prometheus-31.0.2.tgz|assets/charts.sha256|https://prometheus-community.github.io/helm-charts/prometheus-31.0.2.tgz|none"
  "helm|.|grafana-10.5.15.tgz|assets/charts/grafana-10.5.15.tgz|assets/charts.sha256|https://grafana.github.io/helm-charts/grafana-10.5.15.tgz|none"
  "raw|connectors|confluentinc-kafka-connect-datagen-0.7.4.zip|assets/plugins/confluentinc-kafka-connect-datagen-0.7.4.zip|assets/plugins/SHA256SUMS-connectors.txt|https://hub-downloads.confluent.io/api/plugins/confluentinc/kafka-connect-datagen/versions/0.7.4/confluentinc-kafka-connect-datagen-0.7.4.zip|none"
  "raw|connectors|confluentinc-kafka-connect-http-source-1.0.7.zip|assets/plugins/confluentinc-kafka-connect-http-source-1.0.7.zip|assets/plugins/SHA256SUMS-connectors.txt|https://hub-downloads.confluent.io/api/plugins/confluentinc/kafka-connect-http-source/versions/1.0.7/confluentinc-kafka-connect-http-source-1.0.7.zip|none"
  "raw|connectors|confluentinc-kafka-connect-jdbc-10.9.10.zip|assets/plugins/confluentinc-kafka-connect-jdbc-10.9.10.zip|assets/plugins/SHA256SUMS-connectors.txt|https://hub-downloads.confluent.io/api/plugins/confluentinc/kafka-connect-jdbc/versions/10.9.10/confluentinc-kafka-connect-jdbc-10.9.10.zip|none"
  "raw|connectors|confluentinc-kafka-connect-s3-12.1.16.zip|assets/plugins/confluentinc-kafka-connect-s3-12.1.16.zip|assets/plugins/SHA256SUMS-connectors.txt|https://hub-downloads.confluent.io/api/plugins/confluentinc/kafka-connect-s3/versions/12.1.16/confluentinc-kafka-connect-s3-12.1.16.zip|none"
  "raw|connectors|confluentinc-kafka-connect-spooldir-2.0.72.zip|assets/plugins/confluentinc-kafka-connect-spooldir-2.0.72.zip|assets/plugins/SHA256SUMS-connectors.txt|https://hub-downloads.confluent.io/api/plugins/confluentinc/kafka-connect-spooldir/versions/2.0.72/confluentinc-kafka-connect-spooldir-2.0.72.zip|none"
  "raw|connectors|confluentinc-kafka-connect-syslog-1.5.19.zip|assets/plugins/confluentinc-kafka-connect-syslog-1.5.19.zip|assets/plugins/SHA256SUMS-connectors.txt|https://hub-downloads.confluent.io/api/plugins/confluentinc/kafka-connect-syslog/versions/1.5.19/confluentinc-kafka-connect-syslog-1.5.19.zip|none"
  "raw|connectors|splunk-kafka-connect-splunk-2.3.0.zip|assets/plugins/splunk-kafka-connect-splunk-2.3.0.zip|assets/plugins/SHA256SUMS-connectors.txt|https://github.com/splunk/kafka-connect-splunk/releases/download/v2.3.0/splunk-kafka-connect-splunk-2.3.0.zip|none"
)

for item in "${ITEMS[@]}"; do
  IFS='|' read -r mode dir filename destrel manifest src archive <<< "${item}"
  seed_one "${mode}" "${dir}" "${filename}" "${destrel}" "${manifest}" "${src}" "${archive}"
done

mkdir -p "${PROJECT_DIR}/assets/plugins"
install -m 644 "${REPO_DIR}/assets/plugins/SHA256SUMS-connectors.txt" "${PROJECT_DIR}/assets/plugins/SHA256SUMS-connectors.txt"
echo "SEED-OK: 3 tool, 4 chart, 7 plugin connector siap di Nexus dan ${PROJECT_DIR}/assets"
