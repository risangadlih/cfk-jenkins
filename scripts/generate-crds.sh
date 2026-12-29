#!/usr/bin/env bash
# generate-crs.sh - Render CR dari template dengan variabel dari .env.permata.
# Jalankan ulang setelah mengubah .env.permata agar CR mengikuti sumber kebenaran.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"
ENV_FILE="${ENVFILE:-${PROJECT_DIR}/env/.env.dev}"
CR_DIR="${PROJECT_DIR}/crds"

if [ -f "${ENV_FILE}" ]; then
  # shellcheck source=/dev/null
  source "${ENV_FILE}"
else
  echo "HILANG: ${ENV_FILE}. Salin dari env/.env.dev.template lalu isi nilai." >&2
  exit 1
fi

# Variabel yang wajib terisi sebelum render.
for V in NAMESPACE TRAEFIK_NAMESPACE DOMAIN INGRESS_VIP REGISTRY NEXUS_URL STORAGE_CLASS \
         LDAP_HOST LDAP_PORT LDAP_USER_BASE LDAP_GROUP_BASE RBAC_PRINCIPAL MDS_ADMIN_USER KAFKA_USER \
         KAFKA_NODE_0 KAFKA_NODE_1 KAFKA_NODE_2 KAFKA_NODE_3 \
         KRAFT_NODE_0 KRAFT_NODE_1 KRAFT_NODE_2 CONNECT_NODE_0 CONNECT_NODE_1 \
         SR_NODE_0 SR_NODE_1 KSQL_NODE_0 KSQL_NODE_1 C3_NODE; do
  [ -n "${!V:-}" ] || { echo "KOSONG: ${V} belum diisi di ${ENV_FILE}" >&2; exit 1; }
done

# Hanya variabel non-secret untuk generate-crs. Secret (password) di-substitusi saat apply di Jenkins.
VARS='${NAMESPACE} ${TRAEFIK_NAMESPACE} ${DOMAIN} ${REGISTRY} ${NEXUS_URL} ${STORAGE_CLASS} ${LDAP_HOST} ${LDAP_PORT} ${LDAP_USER_BASE} ${LDAP_GROUP_BASE} ${RBAC_PRINCIPAL} ${MDS_ADMIN_USER} ${KAFKA_USER} ${KAFKA_NODE_0} ${KAFKA_NODE_1} ${KAFKA_NODE_2} ${KAFKA_NODE_3} ${KRAFT_NODE_0} ${KRAFT_NODE_1} ${KRAFT_NODE_2} ${CONNECT_NODE_0} ${CONNECT_NODE_1} ${SR_NODE_0} ${SR_NODE_1} ${KSQL_NODE_0} ${KSQL_NODE_1} ${C3_NODE}'

RENDERED=""
for T in kafka-kraft confluent-components rbac-rolebindings rbac-ftest-rolebindings kafka-restclass traefik-routes bootstrap-service test-client; do
  envsubst "${VARS}" < "${CR_DIR}/${T}.yaml.template" > "${CR_DIR}/${T}.yaml"
  RENDERED="${RENDERED} ${CR_DIR}/${T}.yaml"
done

# Placeholder secret (password) DAN KAFKA_CLUSTER_ID diizinkan tersisa -
# keduanya di-substitusi saat apply di Jenkins (KAFKA_CLUSTER_ID dari
# .status.clusterID Kafka yang sudah Ready; bukan secret tapi dinamis).
# shellcheck disable=SC2086
SECRET_VARS='KAFKA_PASS|MDS_ADMIN_PASS|SR_CLIENT_PASS|CONNECT_CLIENT_PASS|KSQL_CLIENT_PASS|C3_CLIENT_PASS|LDAP_SEARCH_PASSWORD|REGISTRY_PASS|KAFKA_CLUSTER_ID'
if grep -qE '\$\{[A-Z_0-9]+\}' ${RENDERED}; then
  # shellcheck disable=SC2086
  REMAINING=$(grep -nE '\$\{[A-Z_0-9]+\}' ${RENDERED} | grep -vE "${SECRET_VARS}" || true)
  if [ -n "${REMAINING}" ]; then
    echo "${REMAINING}" >&2
    echo "GAGAL: placeholder non-secret belum tergantikan" >&2
    exit 1
  fi
  echo "INFO: placeholder tertunda tersisa (secret + KAFKA_CLUSTER_ID; OK, di-substitusi saat apply)"
fi

echo "CR files generated from templates."
