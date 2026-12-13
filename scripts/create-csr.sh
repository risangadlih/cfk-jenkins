#!/usr/bin/env bash
# create-csr.sh - Buat private key dan CSR untuk pengajuan ke PKI.
# Keluaran: certs/<DOMAIN>.key, certs/<DOMAIN>.csr, certs/<DOMAIN>.cnf.
# Script ini tidak menandatangani dan tidak menyimpan root CA key.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"
CERT_DIR="${CERT_DIR:-${PROJECT_DIR}/certs}"
ENV_FILE="${ENVFILE:-${PROJECT_DIR}/env/.env.dev}"
if [ ! -f "${ENV_FILE}" ]; then
  ENV_FILE="${PROJECT_DIR}/env/.env.dev.template"
  echo "PERINGATAN: env/.env.dev tidak ada, memakai env/.env.dev.template untuk CSR"
fi

# shellcheck source=/dev/null
source "${ENV_FILE}"

: "${DOMAIN:?Set DOMAIN di env dev}"
: "${NAMESPACE:?Set NAMESPACE di env dev}"
: "${INGRESS_VIP:?Set INGRESS_VIP di env dev}"

mkdir -p "${CERT_DIR}"
KEY="${CERT_DIR}/${DOMAIN}.key"
CSR="${CERT_DIR}/${DOMAIN}.csr"
CONF="${CERT_DIR}/${DOMAIN}.cnf"
COMPONENTS="kafka kraftcontroller schemaregistry connect ksqldb controlcenter restproxy"

{
  echo "[req]"
  echo "default_bits = 2048"
  echo "prompt = no"
  echo "default_md = sha256"
  echo "distinguished_name = dn"
  echo "req_extensions = v3_req"
  echo "[dn]"
  echo "C = ID"
  echo "ST = Jakarta"
  echo "L = Jakarta"
  echo "O = Metrodata Electronics"
  echo "OU = IT Infrastructure"
  echo "CN = *.${DOMAIN}"
  echo "[v3_req]"
  echo "basicConstraints = CA:FALSE"
  echo "keyUsage = digitalSignature, keyEncipherment"
  echo "extendedKeyUsage = serverAuth"
  echo "subjectAltName = @alt_names"
  echo "[alt_names]"
  N=0
  add() { N=$((N+1)); echo "DNS.${N} = $1"; }
  add "${DOMAIN}"
  add "*.${DOMAIN}"
  for C in ${COMPONENTS}; do
    add "*.${C}.${NAMESPACE}.svc.cluster.local"
    add "*.${C}.${DOMAIN}"
  done
  add "*.${NAMESPACE}.svc.cluster.local"
  add "*.${NAMESPACE}.svc"
  echo "IP.1 = ${INGRESS_VIP}"
} > "${CONF}"

if [ ! -s "${KEY}" ]; then
  openssl genrsa -out "${KEY}" 2048
  chmod 600 "${KEY}"
fi
openssl req -new -key "${KEY}" -out "${CSR}" -config "${CONF}"
openssl req -in "${CSR}" -noout -verify >/dev/null
echo "CSR: ${CSR}"
echo "KEY: ${KEY}"
echo "CSR-SIAP"
