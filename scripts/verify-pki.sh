#!/usr/bin/env bash
# verify-pki.sh - Verifikasi Secret TLS yang disiapkan platform (mode external-pki).
# Tidak membuat atau menandatangani sertifikat.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"
ENV_FILE="${ENVFILE:-${PROJECT_DIR}/env/.env.dev}"

# shellcheck source=/dev/null
source "${ENV_FILE}"

: "${NAMESPACE:?Set NAMESPACE}"
: "${TRAEFIK_NAMESPACE:?Set TRAEFIK_NAMESPACE}"

MODE="${1:-full}"
SERVER_SECRETS="kafka-tls kraftcontroller-tls schemaregistry-tls connect-tls ksqldb-tls controlcenter-tls prometheus-tls alertmanager-tls"
TMP=$(mktemp -d)
trap 'rm -rf "${TMP}"' EXIT

check_pem_secret() {
  NS="$1"; NAME="$2"
  for K in fullchain.pem cacerts.pem privkey.pem; do
    if ! kubectl -n "${NS}" get secret "${NAME}" -o "jsonpath={.data.${K//./\\.}}" | grep -q .; then
      echo "GAGAL PKI: secret ${NS}/${NAME} tidak memuat ${K}"; exit 1
    fi
  done
  kubectl -n "${NS}" get secret "${NAME}" -o jsonpath='{.data.fullchain\.pem}' | base64 -d > "${TMP}/fullchain.pem"
  kubectl -n "${NS}" get secret "${NAME}" -o jsonpath='{.data.cacerts\.pem}' | base64 -d > "${TMP}/cacerts.pem"
  kubectl -n "${NS}" get secret "${NAME}" -o jsonpath='{.data.privkey\.pem}' | base64 -d > "${TMP}/privkey.pem"
  openssl verify -CAfile "${TMP}/cacerts.pem" "${TMP}/fullchain.pem" >/dev/null
  echo "PKI-OK: ${NS}/${NAME}"
}

if [ "${MODE}" != "traefik-only" ]; then
  for S in ${SERVER_SECRETS}; do
    check_pem_secret "${NAMESPACE}" "${S}"
  done
  if ! kubectl -n "${NAMESPACE}" get secret rootca >/dev/null 2>&1; then
    echo "GAGAL PKI: secret ${NAMESPACE}/rootca tidak ada"; exit 1
  fi
fi
if ! kubectl -n "${TRAEFIK_NAMESPACE}" get secret traefik-tls >/dev/null 2>&1; then
  echo "GAGAL PKI: secret ${TRAEFIK_NAMESPACE}/traefik-tls tidak ada"; exit 1
fi
echo "TRAEFIK-PKI-OK"
echo "PKI-VERIFY-SELESAI"
