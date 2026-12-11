#!/usr/bin/env bash
# rotate-jenkins-admin.sh - Ganti password admin Jenkins lewat REST API.
# Dipakai sekali saat migrasi dari password lama ke JENKINS_ADMIN_PASS.
# Pemakaian: OLD_PASS=<lama> bash scripts/manual/rotate-jenkins-admin.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
# shellcheck source=/dev/null
. "${PROJECT_DIR}/.env.permata"

: "${OLD_PASS:?Set OLD_PASS ke password admin saat ini}"
: "${JENKINS_ADMIN_PASS:?Set JENKINS_ADMIN_PASS di .env.permata}"
: "${JENKINS_NAMESPACE:?Set JENKINS_NAMESPACE di .env.permata}"

PORT="${JENKINS_LOCAL_PORT:-18090}"
kubectl -n "${JENKINS_NAMESPACE}" port-forward svc/jenkins "${PORT}:8080" >/dev/null 2>&1 &
PF_PID=$!
trap 'kill ${PF_PID} 2>/dev/null || true' EXIT

for _ in $(seq 1 30); do
  curl -sf -o /dev/null "http://127.0.0.1:${PORT}/login" && break
  sleep 1
done

CRUMB_JSON=$(curl -sf -u "${JENKINS_ADMIN_USER}:${OLD_PASS}" \
  "http://127.0.0.1:${PORT}/crumbIssuer/api/json")
CRUMB=$(printf '%s' "${CRUMB_JSON}" | sed -n 's/.*"crumb":"\([^"]*\)".*/\1/p')
FIELD=$(printf '%s' "${CRUMB_JSON}" | sed -n 's/.*"crumbRequestField":"\([^"]*\)".*/\1/p')
[ -n "${CRUMB}" ] || { echo "GAGAL: crumb tidak didapat, password lama salah?" >&2; exit 1; }

SCRIPT=$(cat <<EOF
import hudson.security.HudsonPrivateSecurityRealm
def realm = Jenkins.instance.securityRealm
def user = realm.getUser("${JENKINS_ADMIN_USER}")
user.addProperty(hudson.security.HudsonPrivateSecurityRealm.Details.fromPlainPassword("${JENKINS_ADMIN_PASS}"))
Jenkins.instance.save()
println "password-rotated"
EOF
)

OUT=$(curl -sf -u "${JENKINS_ADMIN_USER}:${OLD_PASS}" \
  -H "${FIELD}: ${CRUMB}" \
  --data-urlencode "script=${SCRIPT}" \
  "http://127.0.0.1:${PORT}/scriptText")
printf '%s\n' "${OUT}"
printf '%s' "${OUT}" | grep -q password-rotated || { echo "GAGAL: rotasi tidak terkonfirmasi" >&2; exit 1; }

curl -sf -o /dev/null -u "${JENKINS_ADMIN_USER}:${JENKINS_ADMIN_PASS}" \
  "http://127.0.0.1:${PORT}/api/json"
echo "Password admin Jenkins diganti dan login baru terverifikasi."

kubectl -n "${JENKINS_NAMESPACE}" patch secret jenkins --type merge \
  -p "{\"stringData\":{\"jenkins-admin-password\":\"${JENKINS_ADMIN_PASS}\"}}"
echo "Secret jenkins disinkronkan."
