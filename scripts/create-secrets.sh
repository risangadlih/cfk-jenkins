#!/usr/bin/env bash
# create-secrets.sh - Buat secret Kubernetes untuk namespace epslog.
# Mode external-pki: Secret TLS dibuat dari CERT_FULLCHAIN, CERT_CACERTS, CERT_PRIVKEY
# (credential dev-pki-fullchain, dev-pki-cacerts, dev-pki-privkey).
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

# Gate unik: dua kredensial tidak boleh sama satu dengan yang lain, kecuali
# keduanya milik principal tunggal dev (RBAC_PRINCIPAL). Hanya nama variabel
# yang dicetak; nilai tidak pernah ditulis ke disk/log.
# NEXUS_PASS dan REGISTRY_PASS sengaja tidak masuk daftar: pull-secret boleh
# memakai kredensial registry yang sama.
PRINCIPAL_PW_VARS=" KAFKA_PASS MDS_ADMIN_PASS SR_CLIENT_PASS CONNECT_CLIENT_PASS KSQL_CLIENT_PASS C3_CLIENT_PASS LDAP_SEARCH_PASSWORD "
same_principal_var() {
  case "${PRINCIPAL_PW_VARS}" in *" $1 "*) ;; *) return 1 ;; esac
  case "$1" in
    KAFKA_PASS) U="${KAFKA_USER:-}" ;;
    MDS_ADMIN_PASS) U="${MDS_ADMIN_USER:-}" ;;
    SR_CLIENT_PASS) U="${SR_CLIENT_USER:-}" ;;
    CONNECT_CLIENT_PASS) U="${CONNECT_CLIENT_USER:-}" ;;
    KSQL_CLIENT_PASS) U="${KSQL_CLIENT_USER:-}" ;;
    C3_CLIENT_PASS) U="${C3_CLIENT_USER:-}" ;;
    LDAP_SEARCH_PASSWORD)
      case "${LDAP_SEARCH_USER:-}" in
        *"CN=${RBAC_PRINCIPAL:-cflt_adm},"*) return 0 ;;
        *) return 1 ;;
      esac ;;
    *) return 1 ;;
  esac
  [ "${U}" = "${RBAC_PRINCIPAL:-cflt_adm}" ]
}
declare -A PW_SEEN=()
pw_dup=0
for PW_VAR in KAFKA_PASS MDS_ADMIN_PASS SR_CLIENT_PASS CONNECT_CLIENT_PASS KSQL_CLIENT_PASS C3_CLIENT_PASS LDAP_SEARCH_PASSWORD JENKINS_ADMIN_PASS TRAEFIK_DASHBOARD_PASS GRAFANA_ADMIN_PASS; do
  PW_VAL="${!PW_VAR:-}"
  if [ -z "${PW_VAL}" ]; then
    continue
  fi
  if [ -n "${PW_SEEN[${PW_VAL}]+x}" ]; then
    PREV_VAR="${PW_SEEN[${PW_VAL}]}"
    if same_principal_var "${PW_VAR}" && same_principal_var "${PREV_VAR}"; then
      echo "OK: ${PW_VAR} dan ${PREV_VAR} memakai password principal ${RBAC_PRINCIPAL:-tunggal}."
    else
      echo "KONFLIK: ${PW_VAR} nilainya sama dengan ${PREV_VAR}." >&2
      pw_dup=1
    fi
  else
    PW_SEEN["${PW_VAL}"]="${PW_VAR}"
  fi
done
if [ "${pw_dup}" = "1" ]; then
  if [ "${ALLOW_DUPLICATE_PASSWORDS:-0}" = "1" ]; then
    echo "PERINGATAN: password sama diizinkan eksplisit lewat ALLOW_DUPLICATE_PASSWORDS=1; lanjut." >&2
  else
    echo "WAJIB UNIK: perbaiki password yang bentrok di .env.permata, lalu jalankan ulang script." >&2
    exit 1
  fi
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
KAFKA_USER="${KAFKA_USER:-${RBAC_PRINCIPAL:-cflt_adm}}"
SR_USER="${SR_CLIENT_USER:-${RBAC_PRINCIPAL:-cflt_adm}}"
CONNECT_USER="${CONNECT_CLIENT_USER:-${RBAC_PRINCIPAL:-cflt_adm}}"
KSQL_USER="${KSQL_CLIENT_USER:-${RBAC_PRINCIPAL:-cflt_adm}}"
C3_USER="${C3_CLIENT_USER:-${RBAC_PRINCIPAL:-cflt_adm}}"
MDS_USER="${MDS_ADMIN_USER:-${RBAC_PRINCIPAL:-cflt_adm}}"
for U in KAFKA_USER SR_USER CONNECT_USER KSQL_USER C3_USER MDS_USER; do
  [ "${!U}" = "${RBAC_PRINCIPAL:-cflt_adm}" ] || {
    echo "PERINGATAN: ${U}=${!U} berbeda dari RBAC_PRINCIPAL=${RBAC_PRINCIPAL:-cflt_adm}; mode satu principal dev tidak aktif untuk akun ini." >&2; }
done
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

# 5. Secret TLS komponen. Delapan komponen memakai sertifikat yang sama dari platform.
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
create_tls_secret "prometheus"
create_tls_secret "alertmanager"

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
