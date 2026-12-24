#!/usr/bin/env bash
# bootstrap-jenkins.sh - Fresh install Jenkins (gate tanpa job/credential proyek).
# Password admin dibuat otomatis oleh chart Helm di Secret jenkins.
# Prasyarat: kubectl, helm, Traefik sudah terpasang, PVC confluent-project siap.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"
# shellcheck source=/dev/null
. "${PROJECT_DIR}/.env.permata"

JENKINS_NAMESPACE="${JENKINS_NAMESPACE:-jenkins}"
REGISTRY="${REGISTRY:-lb-svr.playground.id:8082}"
JENKINS_URL="${JENKINS_URL:-https://jenkins.permata.playground.id}"
[ -n "${JENKINS_NODE:-}" ] || { echo "GAGAL: JENKINS_NODE kosong"; exit 1; }

kubectl create namespace "${JENKINS_NAMESPACE}" --dry-run=client -o yaml | kubectl apply -f -
kubectl -n "${JENKINS_NAMESPACE}" get secret confluent-registry >/dev/null 2>&1 || {
  echo "GAGAL: pull-secret confluent-registry belum ada. Jalankan infra deploy lebih dulu."
  exit 1
}

envsubst < "${PROJECT_DIR}/crs/jenkins-project-pvc.yaml" | kubectl apply -f -

TMP_VALUES=$(mktemp)
trap 'rm -f "${TMP_VALUES}"' EXIT
envsubst < "${PROJECT_DIR}/values/jenkins-values.yaml" > "${TMP_VALUES}"
if grep -q 'pipelineJob\|existingSecret\|JENKINS_ADMIN_PASS' "${TMP_VALUES}"; then
  echo "GAGAL: values instalasi memuat job atau kredensial proyek"
  exit 1
fi

CHART=$(ls "${PROJECT_DIR}"/assets/charts/jenkins-*.tgz | head -n 1)
[ -n "${CHART}" ] || { echo "GAGAL: chart Jenkins tidak ada"; exit 1; }

helm upgrade --install jenkins "${CHART}" \
  --namespace "${JENKINS_NAMESPACE}" \
  --set controller.image.registry="${REGISTRY}" \
  --set agent.image.registry="${REGISTRY}" \
  --wait --timeout 10m \
  -f "${TMP_VALUES}"

kubectl -n "${JENKINS_NAMESPACE}" rollout status statefulset/jenkins --timeout=600s
kubectl -n "${JENKINS_NAMESPACE}" get pods -o wide

# Gate fresh install memakai password admin yang dibuat chart, bukan .env.permata.
kubectl -n "${JENKINS_NAMESPACE}" exec jenkins-0 -c jenkins -- sh -c '
set -eu
PASS=$(cat /run/secrets/additional/chart-admin-password)
curl -fsS -u "admin:${PASS}" "http://127.0.0.1:8080/api/json?tree=jobs%5Bname%5D" | grep -q "\"jobs\":\[\]"
curl -fsS -u "admin:${PASS}" "http://127.0.0.1:8080/credentials/store/system/domain/_/api/json?tree=credentials%5Bid%5D" | grep -q "\"credentials\":\[\]"
ls /var/jenkins_home/plugins/job-dsl.jpi >/dev/null
grep -q "cflt-agent" /var/jenkins_home/casc_configs/jcasc-default-config.yaml
echo "FRESH-GATE-OK: jobs=0 credentials=0 admin=chart-generated plugins=ok pod-template=ok"
'

echo "Jenkins siap untuk bootstrap proyek: ${JENKINS_URL}"
