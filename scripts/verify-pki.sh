#!/usr/bin/env bash
# verify-pki.sh - Verifikasi Secret TLS yang disiapkan platform (mode external-pki).
# Tidak membuat atau menandatangani sertifikat.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"
ENV_FILE="${ENVFILE:-${PROJECT_DIR}/env/.env.dev}"
if [ ! -f "${ENV_FILE}" ]; then
  ENV_FILE="${PROJECT_DIR}/env/.env.dev.template"
  echo "PERINGATAN: env/.env.dev tidak ada, memakai env/.env.dev.template"
fi

# shellcheck source=/dev/null
source "${ENV_FILE}"

: "${NAMESPACE:?Set NAMESPACE}"
: "${TRAEFIK_NAMESPACE:?Set TRAEFIK_NAMESPACE}"

MODE="${1:-full}"
SERVER_SECRETS="kafka-tls kraftcontroller-tls schemaregistry-tls connect-tls ksqldb-tls controlcenter-tls prometheus-tls alertmanager-tls prometheus-client-tls alertmanager-client-tls"
TMP=$(mktemp -d)
trap 'rm -rf "${TMP}"' EXIT

check_pem_secret() {
  NS="$1"; NAME="$2"
  for K in fullchain.pem cacerts.pem privkey.pem; do
    if ! kubectl -n "${NS}" get secret "${NAME}" -o "jsonpath={.data.${K//./\\.}}" 2>/dev/null | grep -q .; then
      echo "GAGAL PKI: secret ${NS}/${NAME} tidak memuat ${K}"; exit 1
    fi
  done
  kubectl -n "${NS}" get secret "${NAME}" -o jsonpath='{.data.fullchain\.pem}' | base64 -d > "${TMP}/fullchain.pem"
  kubectl -n "${NS}" get secret "${NAME}" -o jsonpath='{.data.cacerts\.pem}' | base64 -d > "${TMP}/cacerts.pem"
  kubectl -n "${NS}" get secret "${NAME}" -o jsonpath='{.data.privkey\.pem}' | base64 -d > "${TMP}/privkey.pem"
  openssl verify -CAfile "${TMP}/cacerts.pem" "${TMP}/fullchain.pem" >/dev/null
  echo "PKI-OK: ${NS}/${NAME}"
}

if [ "${MODE}" = "full" ] || [ -z "${MODE}" ]; then
  for S in ${SERVER_SECRETS}; do
    check_pem_secret "${NAMESPACE}" "${S}"
  done
  kubectl -n "${NAMESPACE}" get secret rootca >/dev/null 2>&1 || { echo "GAGAL PKI: secret ${NAMESPACE}/rootca tidak ada"; exit 1; }
fi
check_traefik_tls() {
  NS="$1"
  kubectl -n "${NS}" get secret traefik-tls >/dev/null 2>&1 || { echo "GAGAL PKI: secret ${NS}/traefik-tls tidak ada"; exit 1; }
  echo "TRAEFIK-PKI-OK: ${NS}"
}

case "${MODE}" in
  traefik-only)
    check_traefik_tls "${TRAEFIK_NAMESPACE}" ;;
  monitoring-only)
    check_traefik_tls "${MONITORING_NAMESPACE:?Set MONITORING_NAMESPACE}" ;;
  *)
    check_traefik_tls "${NAMESPACE}"
    check_traefik_tls "${JENKINS_NAMESPACE:?Set JENKINS_NAMESPACE}"
    if ! kubectl -n "${NAMESPACE}" get secret rootca -o jsonpath='{.data.ca\.crt}' 2>/dev/null | grep -q .; then
      echo "GAGAL PKI: secret ${NAMESPACE}/rootca tidak memuat ca.crt"; exit 1
    fi ;;
esac
echo "TRAEFIK-PKI-OK"
echo "PKI-VERIFY-SELESAI"
