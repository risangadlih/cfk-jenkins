#!/usr/bin/env bash
# create-certs.sh - Buat sertifikat TLS untuk domain ${DOMAIN}.
# Ditandatangani Root CA Playground di certs/rootca.crt.
# Nilai domain, namespace, IP, dan node berasal dari .env.permata.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"
CERT_DIR="${CERT_DIR:-${PROJECT_DIR}/certs}"
ENV_FILE="${ENVFILE:-${PROJECT_DIR}/env/.env.dev}"

# shellcheck source=/dev/null
source "${ENV_FILE}"

: "${DOMAIN:?Set DOMAIN di .env.permata}"
NS="${NAMESPACE:?Set NAMESPACE di .env.permata}"
VIP="${INGRESS_VIP:?Set INGRESS_VIP di .env.permata}"
NODES="${CLUSTER_NODES:?Set CLUSTER_NODES di .env.permata}"

mkdir -p "${CERT_DIR}"
cd "${CERT_DIR}"

DAYS=365
ROOT_CA_CERT="${CERT_DIR}/rootca.crt"
ROOT_CA_KEY="${CERT_DIR}/rootca.key"

# Root CA Playground wajib sudah disalin; jangan buat CA baru diam-diam
# karena cluster tidak akan memercayainya.
if [ ! -s "${ROOT_CA_CERT}" ] || [ ! -s "${ROOT_CA_KEY}" ]; then
  echo "HILANG: ${ROOT_CA_CERT} atau ${ROOT_CA_KEY}." >&2
  echo "Salin Root CA Playground lebih dulu (lihat Section 2.1 runbook)." >&2
  exit 1
fi

# SAN standar tiap komponen: nama service, pod wildcard, dan VIP ingress.
svc_san() {
  local NAME=$1
  printf 'DNS:%s.%s,DNS:*.%s.%s.svc.cluster.local,DNS:%s.%s.svc.cluster.local,IP:%s' \
    "${NAME}" "${DOMAIN}" "${NAME}" "${NS}" "${NAME}" "${NS}" "${VIP}"
}

# SAN untuk node cluster.
node_san() {
  local OUT=""
  for N in ${NODES}; do
    OUT="${OUT}${OUT:+,}DNS:${N}"
  done
  printf '%s' "${OUT}"
}

# 1. Function helper untuk buat server cert dengan SAN
# Idempotensi: lewati regenerasi jika cert+key sudah ada dan masih valid.
# FORCE=1 memaksa regenerasi semua sertifikat.
generate_cert() {
  local NAME=$1
  local SAN_LIST=$2

  if [ "${FORCE:-0}" != "1" ] \
     && [ -s "${NAME}.crt" ] && [ -s "${NAME}.key" ] \
     && openssl x509 -checkend 864000 -noout -in "${NAME}.crt" >/dev/null 2>&1; then
    echo "SKIP: ${NAME}.crt masih valid (>=10 hari). Pakai FORCE=1 untuk regenerasi."
    return 0
  fi

  openssl genrsa -out "${NAME}.key" 2048
  openssl req -new -key "${NAME}.key" -out "${NAME}.csr" \
    -subj "/C=ID/ST=DKI Jakarta/L=Jakarta/O=Bank Permata/OU=Confluent/CN=${NAME}.${DOMAIN}"

  cat > "${NAME}.ext" <<EOF
authorityKeyIdentifier=keyid,issuer
basicConstraints=CA:FALSE
keyUsage = digitalSignature, nonRepudiation, keyEncipherment, dataEncipherment
extendedKeyUsage = serverAuth, clientAuth
subjectAltName = ${SAN_LIST}
EOF

  openssl x509 -req -in "${NAME}.csr" -CA "${ROOT_CA_CERT}" -CAkey "${ROOT_CA_KEY}" -CAcreateserial \
    -out "${NAME}.crt" -days "${DAYS}" -sha256 -extfile "${NAME}.ext"
  rm -f "${NAME}.csr" "${NAME}.ext"
}

# 3. Buat sertifikat komponen
generate_cert "kafka" "DNS:kafka.${DOMAIN},DNS:kafka-bootstrap.${DOMAIN},DNS:kafka-0.${DOMAIN},DNS:kafka-1.${DOMAIN},DNS:kafka-2.${DOMAIN},DNS:b0.${DOMAIN},DNS:b1.${DOMAIN},DNS:b2.${DOMAIN},DNS:*.kafka.${NS}.svc.cluster.local,DNS:kafka.${NS}.svc.cluster.local,IP:${VIP}"
generate_cert "kraftcontroller" "$(svc_san kraftcontroller)"
generate_cert "schemaregistry" "$(svc_san schemaregistry)"
generate_cert "connect" "$(svc_san connect)"
generate_cert "ksqldb" "$(svc_san ksqldb)"
generate_cert "controlcenter" "$(svc_san controlcenter)"
generate_cert "prometheus" "DNS:prometheus.controlcenter.${NS}.svc.cluster.local,DNS:controlcenter.${NS}.svc.cluster.local,IP:${VIP}"
generate_cert "alertmanager" "DNS:alertmanager.controlcenter.${NS}.svc.cluster.local,DNS:controlcenter.${NS}.svc.cluster.local,IP:${VIP}"
generate_cert "prometheus-client" "DNS:prometheus-client.${NS}.svc.cluster.local,DNS:*.${NS}.svc.cluster.local"
generate_cert "alertmanager-client" "DNS:alertmanager-client.${NS}.svc.cluster.local,DNS:*.${NS}.svc.cluster.local"
generate_cert "traefik-wildcard" "DNS:*.${DOMAIN},DNS:${DOMAIN},$(node_san),IP:${VIP}"

# 4. Buat client certificate untuk mTLS internal/admin (idempoten juga)
if [ "${FORCE:-0}" = "1" ] || [ ! -s client.crt ] || [ ! -s client.key ] \
   || ! openssl x509 -checkend 864000 -noout -in client.crt >/dev/null 2>&1; then
  openssl genrsa -out client.key 2048
  openssl req -new -key client.key -out client.csr -subj "/C=ID/ST=DKI Jakarta/L=Jakarta/O=Bank Permata/OU=Client/CN=client"
  cat > client.ext <<EOF
basicConstraints=CA:FALSE
keyUsage=digitalSignature,keyEncipherment
extendedKeyUsage=clientAuth
EOF
  openssl x509 -req -in client.csr -CA "${ROOT_CA_CERT}" -CAkey "${ROOT_CA_KEY}" -CAcreateserial -out client.crt -days "${DAYS}" -sha256 -extfile client.ext
  rm -f client.csr client.ext
else
  echo "SKIP: client.crt masih valid (>=10 hari). Pakai FORCE=1 untuk regenerasi."
fi

# Gate: SAN wildcard Traefik harus memuat setiap node cluster.
openssl x509 -in traefik-wildcard.crt -noout -text | grep -A2 "Subject Alternative Name" | head -3
for N in ${NODES}; do
  openssl x509 -in traefik-wildcard.crt -noout -text | grep -q "DNS:${N}" || { echo "HILANG SAN: ${N}" >&2; exit 1; }
done

echo "Sertifikat TLS berhasil dibuat di ${CERT_DIR}"
