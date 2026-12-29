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
: "${PKI_CN:?Set PKI_CN di env dev}"
: "${PKI_NODE_DNS:?Set PKI_NODE_DNS di env dev}"
: "${PKI_COMPONENTS:?Set PKI_COMPONENTS di env dev}"
: "${PKI_IPS:?Set PKI_IPS di env dev}"

read -r -a NODES <<< "${PKI_NODE_DNS}"
read -r -a COMPONENTS <<< "${PKI_COMPONENTS}"
read -r -a IPS <<< "${PKI_IPS}"
[ "${#NODES[@]}" -eq 5 ] || { echo "GAGAL: PKI_NODE_DNS harus 5 DNS node, dapat ${#NODES[@]}." >&2; exit 1; }
[ "${#COMPONENTS[@]}" -eq 7 ] || { echo "GAGAL: PKI_COMPONENTS harus 7 komponen, dapat ${#COMPONENTS[@]}." >&2; exit 1; }
[ "${#IPS[@]}" -eq 5 ] || { echo "GAGAL: PKI_IPS harus 5 IP, dapat ${#IPS[@]}." >&2; exit 1; }

mkdir -p "${CERT_DIR}"
KEY="${CERT_DIR}/${DOMAIN}.key"
CSR="${CERT_DIR}/${DOMAIN}.csr"
CONF="${CERT_DIR}/${DOMAIN}.cnf"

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
  echo "CN = ${PKI_CN}"
  echo "[v3_req]"
  echo "basicConstraints = CA:FALSE"
  echo "keyUsage = digitalSignature, keyEncipherment"
  echo "extendedKeyUsage = serverAuth"
  echo "subjectAltName = @alt_names"
  echo "[alt_names]"
  N=0
  add_dns() { N=$((N + 1)); echo "DNS.${N} = $1"; }
  for H in "${NODES[@]}"; do add_dns "${H}"; done
  add_dns "*.${NAMESPACE}.svc.cluster.local"
  add_dns "${NAMESPACE}.svc.cluster.local"
  for C in "${COMPONENTS[@]}"; do add_dns "*.${C}.${NAMESPACE}.svc.cluster.local"; done
  add_dns "*.${DOMAIN}"
  add_dns "${DOMAIN}"
  for C in "${COMPONENTS[@]}"; do add_dns "*.${C}.${DOMAIN}"; done
  I=0
  for H in "${IPS[@]}"; do I=$((I + 1)); echo "IP.${I} = ${H}"; done
} > "${CONF}"

[ "${N}" -eq 23 ] || { echo "GAGAL: SAN DNS harus 23, dapat ${N}." >&2; exit 1; }

if [ ! -s "${KEY}" ]; then
  openssl genrsa -out "${KEY}" 2048
  chmod 600 "${KEY}"
fi
openssl req -new -key "${KEY}" -out "${CSR}" -config "${CONF}"
openssl req -in "${CSR}" -noout -verify >/dev/null
echo "CSR: ${CSR}"
echo "KEY: ${KEY}"
echo "CSR-SIAP: CN=${PKI_CN} DNS=${N} IP=${#IPS[@]}"
