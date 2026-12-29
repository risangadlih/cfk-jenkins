#!/usr/bin/env bash
# create-secrets.sh - Buat secret Kubernetes untuk namespace epslog.
# Mode external-pki: Secret TLS dibuat dari CERT_FULLCHAIN, CERT_CACERTS, CERT_PRIVKEY
# (credential dev-pki-fullchain, dev-pki-cacerts, dev-pki-privkey).
#
# Dev memakai satu principal layanan LDAP. Semua password layanan memakai
# NEXUS_PASS; hanya TRAEFIK_DASHBOARD_PASS yang harus berbeda dan unik.
set -euo pipefail
umask 077

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"
NAMESPACE=""
CERT_DIR="${CERT_DIR:-${PROJECT_DIR}/certs}"
CERT_FULLCHAIN="${CERT_FULLCHAIN:-${CERT_DIR}/fullchain.pem}"
CERT_CACERTS="${CERT_CACERTS:-${CERT_DIR}/cacerts.pem}"
CERT_PRIVKEY="${CERT_PRIVKEY:-${CERT_DIR}/privkey.pem}"
ENV_FILE="${ENVFILE:-${PROJECT_DIR}/env/.env.dev}"
if [ ! -f "${ENV_FILE}" ]; then
  ENV_FILE="${PROJECT_DIR}/env/.env.dev.template"
  echo "PERINGATAN: env/.env.dev tidak ada, memakai env/.env.dev.template"
fi

# shellcheck source=/dev/null
source "${ENV_FILE}"

# Rahasia tidak boleh lewat argv proses. Wrapper mengubah --from-literal
# menjadi --from-file dari berkas sementara 0600, lalu kubectl asli dipanggil.
SECRET_TMP="$(mktemp -d)"
trap 'rm -rf "${SECRET_TMP}"' EXIT
KUBECTL_BIN="$(command -v kubectl)"
kubectl() {
  local a key val f n=0
  local -a args=()
  for a in "$@"; do
    case "${a}" in
      --from-literal=*)
        key="${a#--from-literal=}"
        val="${key#*=}"
        key="${key%%=*}"
        n=$((n + 1))
        f="${SECRET_TMP}/literal-${n}"
        printf '%s' "${val}" > "${f}"
        args+=("--from-file=${key}=${f}")
        ;;
      *) args+=("${a}") ;;
    esac
  done
  "${KUBECTL_BIN}" "${args[@]}"
}

: "${NAMESPACE:?Set NAMESPACE in .env.permata}"
: "${REGISTRY:?Set REGISTRY in .env.permata}"
: "${LDAP_SEARCH_USER:?Set LDAP_SEARCH_USER in .env.permata}"
: "${TRAEFIK_NAMESPACE:?Set TRAEFIK_NAMESPACE in .env.permata}"
: "${LOCAL_PATH_NAMESPACE:?Set LOCAL_PATH_NAMESPACE in .env.permata}"
: "${CERT_MANAGER_NAMESPACE:?Set CERT_MANAGER_NAMESPACE in .env.permata}"

# Helper: buat pull-secret registry di satu namespace.
create_pull_secret() {
  local NS=$1 DCFG AUTH
  DCFG="${SECRET_TMP}/dockerconfig-${NS}.json"
  AUTH="$(printf '%s:%s' "${REGISTRY_USER}" "${REGISTRY_PASS}" | base64 | tr -d '\n')"
  printf '{"auths":{"%s":{"auth":"%s"}}}\n' "${REGISTRY}" "${AUTH}" > "${DCFG}"
  kubectl create namespace "${NS}" --dry-run=client -o yaml | kubectl apply -f -
  kubectl create secret generic "local-registry" \
    --namespace="${NS}" \
    --type=kubernetes.io/dockerconfigjson \
    --from-file=.dockerconfigjson="${DCFG}" \
    --dry-run=client -o yaml | kubectl apply -f -
}

# Mode awal: hanya siapkan namespace dan pull-secret (dipakai sebelum Traefik/Jenkins).
if [ "${PULL_SECRETS_ONLY:-0}" = "1" ]; then
  : "${REGISTRY_USER:?Set REGISTRY_USER untuk mode PULL_SECRETS_ONLY}"
  : "${REGISTRY_PASS:?Set REGISTRY_PASS untuk mode PULL_SECRETS_ONLY}"
  for NS_SECRET in $(printf '%s\n' "${NAMESPACE}" "${TRAEFIK_NAMESPACE}" "${LOCAL_PATH_NAMESPACE}" "${CERT_MANAGER_NAMESPACE}" | awk '!seen[$0]++'); do
  kubectl get namespace "${NS_SECRET}" >/dev/null 2>&1 || { echo "SKIP-NS: ${NS_SECRET} tidak ada"; continue; }
    create_pull_secret "${NS_SECRET}"
  done
  echo "Pull-secret local-registry siap di namespace infra dan ${NAMESPACE}."
  exit 0
fi

# Non-interaktif: semuanya dibaca dari .env.permata yang sudah disource
# (oleh runbook maupun oleh blok source di atas). Tidak ada prompt.
: "${REGISTRY_USER:?Set REGISTRY_USER in .env.permata}"
: "${REGISTRY_PASS:?Set REGISTRY_PASS in .env.permata}"
: "${NEXUS_PASS:?Set NEXUS_PASS in .env.permata}"
: "${TRAEFIK_DASHBOARD_PASS:?Set TRAEFIK_DASHBOARD_PASS in .env.permata}"
if [ "${TRAEFIK_DASHBOARD_PASS}" = "${NEXUS_PASS}" ]; then
  echo "GAGAL: TRAEFIK_DASHBOARD_PASS harus berbeda dari NEXUS_PASS." >&2
  exit 1
fi

kubectl create namespace "${NAMESPACE}" --dry-run=client -o yaml | kubectl apply -f -

# 1. Registry Secret
# Workload di namespace lain (traefik, jenkins) juga menarik image dari registry
# offline, jadi pull-secret yang sama dibuat di setiap namespace yang dipakai.
for NS_SECRET in $(printf '%s\n' "${NAMESPACE}" "${TRAEFIK_NAMESPACE}" "${LOCAL_PATH_NAMESPACE}" "${CERT_MANAGER_NAMESPACE}" | awk '!seen[$0]++'); do
kubectl get namespace "${NS_SECRET}" >/dev/null 2>&1 || { echo "SKIP-NS: ${NS_SECRET} tidak ada"; continue; }
  create_pull_secret "${NS_SECRET}"
done

# 2. LDAP Bind + inter-broker plain credentials (contoh resmi kraft_sasl_ldap).
# Inter-controller credentials for KRaft controller listener (CFK operator expects these in 'credential' secret).
PRINCIPAL="${RBAC_PRINCIPAL:-cflt_adm}"
kubectl create secret generic credential \
  --namespace="${NAMESPACE}" \
  --from-literal=ldap.txt="username=${LDAP_SEARCH_USER}"$'\n'"password=${NEXUS_PASS}" \
  --from-literal=plain-users.json="{\"${PRINCIPAL}\":\"${NEXUS_PASS}\"}" \
  --from-literal=plain.txt="username=${PRINCIPAL}"$'\n'"password=${NEXUS_PASS}" \
  --from-literal=plain-interbroker.txt="username=${PRINCIPAL}"$'\n'"password=${NEXUS_PASS}" \
  --from-literal=kafka-server-listener-replication-plain-interbroker.txt="username=${PRINCIPAL}"$'\n'"password=${NEXUS_PASS}" \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl create secret generic c3-ldap \
  --namespace="${NAMESPACE}" \
  --from-literal=ldap.txt="username=${LDAP_SEARCH_USER}"$'\n'"password=${NEXUS_PASS}" \
  --dry-run=client -o yaml | kubectl apply -f -

# 2b. Plain JAAS untuk listener LDAP/PLAIN (referensi confluent-deploy).
kubectl create secret generic credential-plain \
  --namespace="${NAMESPACE}" \
  --from-literal=plain-users.json="{\"${PRINCIPAL}\":\"${NEXUS_PASS}\"}" \
  --from-literal=plain.txt="username=${PRINCIPAL}"$'\n'"password=${NEXUS_PASS}" \
  --from-literal=plain-interbroker.txt="username=${PRINCIPAL}"$'\n'"password=${NEXUS_PASS}" \
  --from-literal=plain-jaas.conf="sasl.jaas.config=org.apache.kafka.common.security.plain.PlainLoginModule required username=\"${PRINCIPAL}\" password=\"${NEXUS_PASS}\" user_${PRINCIPAL}=\"${NEXUS_PASS}\";" \
  --from-literal=kafka-server-listener-internal-plain-metrics.txt="username=${PRINCIPAL}"$'\n'"password=${NEXUS_PASS}" \
  --dry-run=client -o yaml | kubectl apply -f -

# 2c. MDS bearer (kafkaRest) dan kredensial KafkaRestClass default.
kubectl create secret generic mds-client \
  --namespace="${NAMESPACE}" \
  --from-literal=bearer.txt="username=${PRINCIPAL}"$'\n'"password=${NEXUS_PASS}" \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl create secret generic rest-credential \
  --namespace="${NAMESPACE}" \
  --from-literal=bearer.txt="username=${PRINCIPAL}"$'\n'"password=${NEXUS_PASS}" \
  --from-literal=basic.txt="username=${PRINCIPAL}"$'\n'"password=${NEXUS_PASS}" \
  --dry-run=client -o yaml | kubectl apply -f -

# 3. MDS Token KeyPair
# Stabil antar build: bila secret cluster sudah ada, pakai itu. Key baru
# memicu roll semua komponen yang memakai token MDS.
if kubectl -n "${NAMESPACE}" get secret mds-token >/dev/null 2>&1; then
  echo "mds-token sudah ada di cluster; dipakai apa adanya."
elif [ -f "${CERT_DIR}/mds-token.key" ]; then
  kubectl create secret generic mds-token \
    --namespace="${NAMESPACE}" \
    --from-file=mdsPublicKey.pem="${CERT_DIR}/mds-token.pub" \
    --from-file=mdsTokenKeyPair.pem="${CERT_DIR}/mds-token.key" \
    --dry-run=client -o yaml | kubectl apply -f -
else
  openssl genrsa -out "${CERT_DIR}/mds-token.key" 2048
  openssl rsa -in "${CERT_DIR}/mds-token.key" -pubout -out "${CERT_DIR}/mds-token.pub"
  kubectl create secret generic mds-token \
    --namespace="${NAMESPACE}" \
    --from-file=mdsPublicKey.pem="${CERT_DIR}/mds-token.pub" \
    --from-file=mdsTokenKeyPair.pem="${CERT_DIR}/mds-token.key" \
    --dry-run=client -o yaml | kubectl apply -f -
fi

# 4. Component Service Account Credentials
# Dev memakai satu principal layanan; semua kredensial memakai username
# PRINCIPAL dan password NEXUS_PASS.
# Helper: buat secret kredensial komponen.
# CFK membaca key bearer.txt (format username=.../password=...) untuk
# dependencies.mds.authentication.type=bearer.
create_user_secret() {
  local SECRET_NAME=$1
  local USER=$2
  local PASS=$3
  kubectl create secret generic "${SECRET_NAME}" \
    --namespace="${NAMESPACE}" \
    --from-literal=username="${USER}" \
    --from-literal=password="${PASS}" \
    --from-literal=bearer.txt="username=${USER}"$'\n'"password=${PASS}" \
    --dry-run=client -o yaml | kubectl apply -f -
}

create_user_secret "client-kafka" "${PRINCIPAL}" "${NEXUS_PASS}"
create_user_secret "client-sr" "${PRINCIPAL}" "${NEXUS_PASS}"
create_user_secret "client-connect" "${PRINCIPAL}" "${NEXUS_PASS}"
create_user_secret "client-ksql" "${PRINCIPAL}" "${NEXUS_PASS}"
create_user_secret "client-c3" "${PRINCIPAL}" "${NEXUS_PASS}"

# 4c. Client SASL/PLAIN secrets untuk autentikasi komponen ke Kafka (listener ldap).
# Format: plain.txt = username=... / password=... (JAAS key plain.txt).
create_plain_secret() {
  local SECRET_NAME=$1
  local USER=$2
  local PASS=$3
  kubectl create secret generic "${SECRET_NAME}" \
    --namespace="${NAMESPACE}" \
    --from-literal=plain.txt="username=${USER}"$'\n'"password=${PASS}" \
    --dry-run=client -o yaml | kubectl apply -f -
}

create_plain_secret "plain-sr" "${PRINCIPAL}" "${NEXUS_PASS}"
create_plain_secret "plain-connect" "${PRINCIPAL}" "${NEXUS_PASS}"
create_plain_secret "plain-ksql" "${PRINCIPAL}" "${NEXUS_PASS}"
create_plain_secret "plain-c3" "${PRINCIPAL}" "${NEXUS_PASS}"

# 4b. Secret MDS bearer untuk referensi LDAP (mds-client-*), pola confluent-deploy.
create_user_secret "mds-client-kafka" "${PRINCIPAL}" "${NEXUS_PASS}"
create_user_secret "mds-client-sr" "${PRINCIPAL}" "${NEXUS_PASS}"
create_user_secret "mds-client-connect" "${PRINCIPAL}" "${NEXUS_PASS}"
create_user_secret "mds-client-ksql" "${PRINCIPAL}" "${NEXUS_PASS}"
create_user_secret "mds-client-c3" "${PRINCIPAL}" "${NEXUS_PASS}"

# 5. Secret TLS komponen. Enam komponen memakai sertifikat yang sama dari platform.
# Nama Secret berbeda karena tiap CR merujuk nama berbeda, bukan karena sertifikat berbeda.
create_tls_secret() {
  local NAME=$1
  kubectl create secret generic "${NAME}-tls" \
    --namespace="${NAMESPACE}" \
    --from-file=fullchain.pem="${CERT_FULLCHAIN}" \
    --from-file=cacerts.pem="${CERT_CACERTS}" \
    --from-file=privkey.pem="${CERT_PRIVKEY}" \
    --dry-run=client -o yaml | kubectl apply -f -
}

create_tls_secret "kafka"
create_tls_secret "kraftcontroller"
create_tls_secret "schemaregistry"
create_tls_secret "connect"
create_tls_secret "ksqldb"
create_tls_secret "controlcenter"

# Secret rootca untuk verifikasi backend HTTPS Traefik (ServersTransport rootCAsSecrets).
kubectl create secret generic rootca \
  --namespace="${NAMESPACE}" \
  --from-file=ca.crt="${CERT_CACERTS}" \
  --dry-run=client -o yaml | kubectl apply -f -

# 7. Confluent License Secret (opsional; default trial)
# Komponen memakai spec.license.globalLicense=true, lisensi di-inject operator CFK.
# Operator tanpa license.secretRef berjalan dengan trial license (30 hari).
# Bila punya lisensi produksi: taruh file DI DALAM project ini, set LICENSE_FILE.
LICENSE_FILE="${LICENSE_FILE:-${SCRIPT_DIR}/../license.txt}"
if [ -f "${LICENSE_FILE}" ]; then
  kubectl create secret generic confluent-license \
    --namespace="${NAMESPACE}" \
    --from-file=license.txt="${LICENSE_FILE}" \
    --dry-run=client -o yaml | kubectl apply -f -
  echo "Secret confluent-license dibuat dari ${LICENSE_FILE}"
else
  echo "TRIAL: ${LICENSE_FILE} tidak ada; komponen memakai trial license operator."
fi

# Wildcard TLS untuk Traefik (namespace bersama dengan Confluent)
if [ "${TRAEFIK_NAMESPACE}" != "${NAMESPACE}" ]; then
  kubectl create namespace "${TRAEFIK_NAMESPACE}" --dry-run=client -o yaml | kubectl apply -f -
fi
kubectl create secret tls traefik-tls \
  --namespace="${TRAEFIK_NAMESPACE}" \
  --cert="${CERT_FULLCHAIN}" \
  --key="${CERT_PRIVKEY}" \
  --dry-run=client -o yaml | kubectl apply -f -
# Kredensial dashboard Traefik. Format file users: user:hash (bcrypt/apr1).
: "${TRAEFIK_DASHBOARD_USER:?Set TRAEFIK_DASHBOARD_USER in .env.permata}"
: "${TRAEFIK_DASHBOARD_PASS:?Set TRAEFIK_DASHBOARD_PASS in .env.permata}"
DASH_HASH=$(openssl passwd -apr1 "${TRAEFIK_DASHBOARD_PASS}")
kubectl create secret generic traefik-dashboard-auth \
  --namespace="${TRAEFIK_NAMESPACE}" \
  --from-literal=users="${TRAEFIK_DASHBOARD_USER}:${DASH_HASH}" \
  --dry-run=client -o yaml | kubectl apply -f -

# TLS Traefik: salinan hanya bila namespace route berbeda dari namespace Traefik.
if [ "${TRAEFIK_NAMESPACE}" != "${NAMESPACE}" ]; then
  kubectl create secret tls traefik-tls \
    --namespace="${NAMESPACE}" \
    --cert="${CERT_FULLCHAIN}" \
    --key="${CERT_PRIVKEY}" \
    --dry-run=client -o yaml | kubectl apply -f -
fi

echo "Secret TLS selesai dibuat di ${NAMESPACE} dan ${TRAEFIK_NAMESPACE}."
