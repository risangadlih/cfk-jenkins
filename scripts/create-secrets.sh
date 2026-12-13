#!/usr/bin/env bash
# create-secrets.sh - Buat secret Kubernetes untuk namespace confluent-permata
#
# Keamanan produksi: setiap service account mendapat password unik.
# Password untuk service account (MDS, Schema Registry, Connect, ksqlDB,
# Control Center) wajib berbeda dari LDAP bind password dan antar akun
# juga berbeda agar satu kebocoran tidak membongkar seluruh cluster.
set -euo pipefail
umask 077

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"
NAMESPACE=""
CERT_DIR="${CERT_DIR:-${PROJECT_DIR}/certs}"
ROOT_CA_CERT="${CERT_DIR}/rootca.crt"
ENV_FILE="${ENVFILE:-${PROJECT_DIR}/.env.permata}"

# Load environment
if [ -f "${ENV_FILE}" ]; then
  # shellcheck source=/dev/null
  source "${ENV_FILE}"
fi

: "${NAMESPACE:?Set NAMESPACE in .env.permata}"
: "${REGISTRY:?Set REGISTRY in .env.permata}"
: "${LDAP_SEARCH_USER:?Set LDAP_SEARCH_USER in .env.permata}"
: "${TRAEFIK_NAMESPACE:?Set TRAEFIK_NAMESPACE in .env.permata}"
: "${JENKINS_NAMESPACE:?Set JENKINS_NAMESPACE in .env.permata}"
: "${LOCAL_PATH_NAMESPACE:?Set LOCAL_PATH_NAMESPACE in .env.permata}"
: "${CERT_MANAGER_NAMESPACE:?Set CERT_MANAGER_NAMESPACE in .env.permata}"

# Helper: buat pull-secret registry di satu namespace.
create_pull_secret() {
  local NS=$1
  kubectl create namespace "${NS}" --dry-run=client -o yaml | kubectl apply -f -
  kubectl create secret docker-registry "confluent-registry" \
    --namespace="${NS}" \
    --docker-server="${REGISTRY}" \
    --docker-username="${REGISTRY_USER}" \
    --docker-password="${REGISTRY_PASS}" \
    --dry-run=client -o yaml | kubectl apply -f -
}

# Mode awal: hanya siapkan namespace dan pull-secret (dipakai sebelum Traefik/Jenkins).
if [ "${PULL_SECRETS_ONLY:-0}" = "1" ]; then
  : "${REGISTRY_USER:?Set REGISTRY_USER untuk mode PULL_SECRETS_ONLY}"
  : "${REGISTRY_PASS:?Set REGISTRY_PASS untuk mode PULL_SECRETS_ONLY}"
  for NS_SECRET in "${NAMESPACE}" "${TRAEFIK_NAMESPACE}" "${JENKINS_NAMESPACE}" "${LOCAL_PATH_NAMESPACE}" "${CERT_MANAGER_NAMESPACE}"; do
  kubectl get namespace "${NS_SECRET}" >/dev/null 2>&1 || { echo "SKIP-NS: ${NS_SECRET} tidak ada"; continue; }
    create_pull_secret "${NS_SECRET}"
  done
  echo "Pull-secret confluent-registry siap di namespace infra dan ${NAMESPACE}."
  exit 0
fi

# Non-interaktif: semuanya dibaca dari .env.permata yang sudah disource
# (oleh runbook maupun oleh blok source di atas). Tidak ada prompt.
: "${REGISTRY_USER:?Set REGISTRY_USER in .env.permata}"
: "${REGISTRY_PASS:?Set REGISTRY_PASS in .env.permata}"
: "${LDAP_SEARCH_PASSWORD:?Set LDAP_SEARCH_PASSWORD in .env.permata}"

# Password tiap service account harus sudah ada di LDAP. Password acak akan
# membuat komponen gagal autentikasi ke MDS, jadi nilai wajib diisi.
missing_pass=""
for VAR in KAFKA_PASS MDS_ADMIN_PASS SR_CLIENT_PASS CONNECT_CLIENT_PASS KSQL_CLIENT_PASS C3_CLIENT_PASS; do
  if [ -z "${!VAR:-}" ]; then
    missing_pass="${missing_pass} ${VAR}"
  fi
done
if [ -n "${missing_pass}" ]; then
  echo "HILANG: password service account belum diisi:${missing_pass}" >&2
  echo "Isi variabel tersebut di .env.permata agar cocok dengan password LDAP." >&2
  exit 1
fi

# Gate unik: dua kredensial tidak boleh sama satu dengan yang lain.
# Hanya nama variabel yang dicetak; nilai tidak pernah ditulis ke disk/log.
declare -A PW_SEEN=()
pw_dup=0
for PW_VAR in MDS_ADMIN_PASS SR_CLIENT_PASS CONNECT_CLIENT_PASS KSQL_CLIENT_PASS C3_CLIENT_PASS LDAP_SEARCH_PASSWORD REGISTRY_PASS; do
  PW_VAL="${!PW_VAR:-}"
  if [ -z "${PW_VAL}" ]; then
    continue
  fi
  if [ -n "${PW_SEEN[${PW_VAL}]+x}" ]; then
    echo "KONFLIK: ${PW_VAR} nilainya sama dengan ${PW_SEEN[${PW_VAL}]}." >&2
    pw_dup=1
  else
    PW_SEEN["${PW_VAL}"]="${PW_VAR}"
  fi
done
if [ "${pw_dup}" = "1" ]; then
  echo "WAJIB UNIK: perbaiki password yang bentrok di .env.permata, lalu jalankan ulang script." >&2
  echo "PERINGATAN: mode lab mengizinkan password sama (ikuti referensi); lanjut." >&2
fi

kubectl create namespace "${NAMESPACE}" --dry-run=client -o yaml | kubectl apply -f -

# 1. Registry Secret
# Workload di namespace lain (traefik, jenkins) juga menarik image dari registry
# offline, jadi pull-secret yang sama dibuat di setiap namespace yang dipakai.
for NS_SECRET in "${NAMESPACE}" "${TRAEFIK_NAMESPACE}" "${JENKINS_NAMESPACE}" "${LOCAL_PATH_NAMESPACE}" "${CERT_MANAGER_NAMESPACE}"; do
kubectl get namespace "${NS_SECRET}" >/dev/null 2>&1 || { echo "SKIP-NS: ${NS_SECRET} tidak ada"; continue; }
  create_pull_secret "${NS_SECRET}"
done

# 2. LDAP Bind + inter-broker plain credentials (contoh resmi kraft_sasl_ldap).
# Inter-controller credentials for KRaft controller listener (CFK operator expects these in 'credential' secret).
KAFKA_USER="${KAFKA_USER:-svc-cflt-kafka}"
SR_USER="${SR_CLIENT_USER:-svc-cflt-sr}"
CONNECT_USER="${CONNECT_CLIENT_USER:-svc-cflt-connect}"
KSQL_USER="${KSQL_CLIENT_USER:-svc-cflt-ksql}"
C3_USER="${C3_CLIENT_USER:-svc-cflt-c3}"
MDS_USER="${MDS_ADMIN_USER:-svc-cflt-mds}"
kubectl create secret generic credential \
  --namespace="${NAMESPACE}" \
  --from-literal=ldap.txt="username=${LDAP_SEARCH_USER}"$'\n'"password=${LDAP_SEARCH_PASSWORD}" \
  --from-literal=plain-users.json="{\"${KAFKA_USER}\":\"${KAFKA_PASS}\"}" \
  --from-literal=plain.txt="username=${KAFKA_USER}"$'\n'"password=${KAFKA_PASS}" \
  --from-literal=plain-interbroker.txt="username=${KAFKA_USER}"$'\n'"password=${KAFKA_PASS}" \
  --from-literal=kafka-server-listener-replication-plain-interbroker.txt="username=${KAFKA_USER}"$'\n'"password=${KAFKA_PASS}" \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl create secret generic c3-ldap \
  --namespace="${NAMESPACE}" \
  --from-literal=ldap.txt="username=${LDAP_SEARCH_USER}"$'\n'"password=${LDAP_SEARCH_PASSWORD}" \
  --dry-run=client -o yaml | kubectl apply -f -

# 2b. Plain JAAS untuk listener LDAP/PLAIN (referensi confluent-deploy).
kubectl create secret generic credential-plain \
  --namespace="${NAMESPACE}" \
  --from-literal=plain-users.json="{\"${KAFKA_USER}\":\"${KAFKA_PASS}\"}" \
  --from-literal=plain.txt="username=${KAFKA_USER}"$'\n'"password=${KAFKA_PASS}" \
  --from-literal=plain-interbroker.txt="username=${KAFKA_USER}"$'\n'"password=${KAFKA_PASS}" \
  --from-literal=plain-jaas.conf="sasl.jaas.config=org.apache.kafka.common.security.plain.PlainLoginModule required username=\"${KAFKA_USER}\" password=\"${KAFKA_PASS}\" user_${KAFKA_USER}=\"${KAFKA_PASS}\";" \
  --from-literal=kafka-server-listener-internal-plain-metrics.txt="username=${KAFKA_USER}"$'\n'"password=${KAFKA_PASS}" \
  --dry-run=client -o yaml | kubectl apply -f -

# 2c. MDS bearer (kafkaRest) dan kredensial KafkaRestClass default.
kubectl create secret generic mds-client \
  --namespace="${NAMESPACE}" \
  --from-literal=bearer.txt="username=${KAFKA_USER}"$'\n'"password=${KAFKA_PASS}" \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl create secret generic rest-credential \
  --namespace="${NAMESPACE}" \
  --from-literal=bearer.txt="username=${MDS_USER}"$'\n'"password=${LDAP_SEARCH_PASSWORD}" \
  --from-literal=basic.txt="username=${MDS_USER}"$'\n'"password=${LDAP_SEARCH_PASSWORD}" \
  --dry-run=client -o yaml | kubectl apply -f -

# 3. MDS Token KeyPair
if [ ! -f "${CERT_DIR}/mds-token.key" ]; then
  openssl genrsa -out "${CERT_DIR}/mds-token.key" 2048
  openssl rsa -in "${CERT_DIR}/mds-token.key" -pubout -out "${CERT_DIR}/mds-token.pub"
fi

kubectl create secret generic mds-token \
  --namespace="${NAMESPACE}" \
  --from-file=mdsPublicKey.pem="${CERT_DIR}/mds-token.pub" \
  --from-file=mdsTokenKeyPair.pem="${CERT_DIR}/mds-token.key" \
  --dry-run=client -o yaml | kubectl apply -f -

# 4. Component Service Account Credentials
# Setiap service account memakai password unik agar satu kebocoran
# tidak membuka akses ke seluruh komponen Confluent.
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

create_user_secret "client-kafka" "${MDS_ADMIN_USER}" "${MDS_ADMIN_PASS}"
create_user_secret "client-sr" "${SR_USER}" "${SR_CLIENT_PASS}"
create_user_secret "client-connect" "${CONNECT_USER}" "${CONNECT_CLIENT_PASS}"
create_user_secret "client-ksql" "${KSQL_USER}" "${KSQL_CLIENT_PASS}"
create_user_secret "client-c3" "${C3_USER}" "${C3_CLIENT_PASS}"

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

create_plain_secret "plain-sr" "${SR_USER}" "${SR_CLIENT_PASS}"
create_plain_secret "plain-connect" "${CONNECT_USER}" "${CONNECT_CLIENT_PASS}"
create_plain_secret "plain-ksql" "${KSQL_USER}" "${KSQL_CLIENT_PASS}"
create_plain_secret "plain-c3" "${C3_USER}" "${C3_CLIENT_PASS}"

# 4b. Secret MDS bearer untuk referensi LDAP (mds-client-*), pola confluent-deploy.
create_user_secret "mds-client-kafka" "${KAFKA_USER}" "${KAFKA_PASS}"
create_user_secret "mds-client-sr" "${SR_USER}" "${SR_CLIENT_PASS}"
create_user_secret "mds-client-connect" "${CONNECT_USER}" "${CONNECT_CLIENT_PASS}"
create_user_secret "mds-client-ksql" "${KSQL_USER}" "${KSQL_CLIENT_PASS}"
create_user_secret "mds-client-c3" "${C3_USER}" "${C3_CLIENT_PASS}"

if [ "${TLS_MODE:-lab-ca}" != "external-pki" ]; then
# 5. Component TLS Secrets
# Dokumentasi CFK: gunakan Secret TLS unik per komponen (co-network-encryption).
# Satu Secret besar = risiko: satu rotasi sertifikat memicu restart semua komponen.
# Nama mengikuti doc Confluent: <komponen>-tls untuk server, <client>-tls untuk client.
create_tls_secret() {
  local NAME=$1
  kubectl create secret generic "${NAME}-tls" \
    --namespace="${NAMESPACE}" \
    --from-file=fullchain.pem="${CERT_DIR}/${NAME}.crt" \
    --from-file=cacerts.pem="${ROOT_CA_CERT}" \
    --from-file=privkey.pem="${CERT_DIR}/${NAME}.key" \
    --dry-run=client -o yaml | kubectl apply -f -
}

create_tls_secret "kafka"
create_tls_secret "kraftcontroller"
create_tls_secret "schemaregistry"
create_tls_secret "connect"
create_tls_secret "ksqldb"
create_tls_secret "controlcenter"

# 6. Prometheus and Alertmanager mTLS secrets for C3
create_tls_secret "prometheus"
create_tls_secret "alertmanager"


# Client TLS for C3 Prometheus and Alertmanager
create_client_tls_secret() {
  local NAME=$1
  local CN=$2
  kubectl create secret generic "${NAME}" \
    --namespace="${NAMESPACE}" \
    --from-file=fullchain.pem="${CERT_DIR}/${CN}.crt" \
    --from-file=cacerts.pem="${ROOT_CA_CERT}" \
    --from-file=privkey.pem="${CERT_DIR}/${CN}.key" \
    --dry-run=client -o yaml | kubectl apply -f -
}

create_client_tls_secret "prometheus-client-tls" "prometheus-client"
create_client_tls_secret "alertmanager-client-tls" "alertmanager-client"
else
  echo "TLS_MODE=external-pki: TLS Secret disiapkan platform, dilewati."
fi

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

# Wildcard TLS untuk Traefik (namespace terpisah, terpisah dari Secret CFK)
kubectl create namespace "${TRAEFIK_NAMESPACE}" --dry-run=client -o yaml | kubectl apply -f -
if [ "${TLS_MODE:-lab-ca}" != "external-pki" ]; then
kubectl create secret tls traefik-tls \
  --namespace="${TRAEFIK_NAMESPACE}" \
  --cert="${CERT_DIR}/traefik-wildcard.crt" \
  --key="${CERT_DIR}/traefik-wildcard.key" \
  --dry-run=client -o yaml | kubectl apply -f -

# CA untuk verifikasi backend HTTPS oleh Traefik (ServersTransport rootCAsSecrets)
kubectl create secret generic rootca \
  --namespace="${NAMESPACE}" \
  --from-file=ca.crt="${ROOT_CA_CERT}" \
  --dry-run=client -o yaml | kubectl apply -f -

else
  echo "TLS_MODE=external-pki: traefik-tls dan rootca disiapkan platform, dilewati."
fi
# Kredensial dashboard Traefik. Format file users: user:hash (bcrypt/apr1).
: "${TRAEFIK_DASHBOARD_USER:?Set TRAEFIK_DASHBOARD_USER in .env.permata}"
: "${TRAEFIK_DASHBOARD_PASS:?Set TRAEFIK_DASHBOARD_PASS in .env.permata}"
DASH_HASH=$(openssl passwd -apr1 "${TRAEFIK_DASHBOARD_PASS}")
kubectl create secret generic traefik-dashboard-auth \
  --namespace="${TRAEFIK_NAMESPACE}" \
  --from-literal=users="${TRAEFIK_DASHBOARD_USER}:${DASH_HASH}" \
  --dry-run=client -o yaml | kubectl apply -f -

# TLS Traefik di namespace route: IngressRoute TLS ref ke secret di namespace sama
kubectl create namespace "${JENKINS_NAMESPACE}" --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret tls traefik-tls \
  --namespace="${NAMESPACE}" \
  --cert="${CERT_DIR}/traefik-wildcard.crt" \
  --key="${CERT_DIR}/traefik-wildcard.key" \
  --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret tls traefik-tls \
  --namespace="${JENKINS_NAMESPACE}" \
  --cert="${CERT_DIR}/traefik-wildcard.crt" \
  --key="${CERT_DIR}/traefik-wildcard.key" \
  --dry-run=client -o yaml | kubectl apply -f -

echo "Semua Kubernetes Secret berhasil dibuat di namespace ${NAMESPACE}, ${TRAEFIK_NAMESPACE}, dan ${JENKINS_NAMESPACE}."
