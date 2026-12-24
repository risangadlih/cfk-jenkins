#!/usr/bin/env bash
# bootstrap-jenkins.sh - Pasang Jenkins sekali dari host.
# Jenkins tidak bisa memasang dirinya sendiri. Setelah script ini selesai,
# seluruh siklus infra dan Confluent dijalankan dari job Jenkins.
# Prasyarat: kubectl, helm, Traefik sudah terpasang, PVC confluent-project siap.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"
# shellcheck source=/dev/null
. "${PROJECT_DIR}/.env.permata"

for T in kubectl helm envsubst; do
  command -v "${T}" >/dev/null || { echo "GAGAL: tool ${T} tidak ada"; exit 1; }
done
for F in values/jenkins-values.yaml crs/jenkins-project-pvc.yaml; do
  [ -s "${PROJECT_DIR}/${F}" ] || { echo "GAGAL: ${F} tidak ada"; exit 1; }
done

kubectl create namespace "${JENKINS_NAMESPACE}" --dry-run=client -o yaml | kubectl apply -f -
kubectl -n "${JENKINS_NAMESPACE}" get secret confluent-registry >/dev/null 2>&1 || {
  echo "GAGAL: pull-secret confluent-registry belum ada. Jalankan infra deploy lebih dulu."
  exit 1
}
[ -n "${JENKINS_ADMIN_USER:-}" ] && [ -n "${JENKINS_ADMIN_PASS:-}" ] || {
  echo "GAGAL: JENKINS_ADMIN_USER atau JENKINS_ADMIN_PASS kosong"
  exit 1
}

envsubst < "${PROJECT_DIR}/crs/jenkins-project-pvc.yaml" | kubectl apply -f -
kubectl -n "${JENKINS_NAMESPACE}" create secret generic jenkins-admin \
  --from-literal=jenkins-admin-user="${JENKINS_ADMIN_USER}" \
  --from-literal=jenkins-admin-password="${JENKINS_ADMIN_PASS}" \
  --dry-run=client -o yaml | kubectl apply -f -

TMP_VALUES=$(mktemp)
trap 'rm -f "${TMP_VALUES}"' EXIT
envsubst < "${PROJECT_DIR}/values/jenkins-values.yaml" > "${TMP_VALUES}"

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
echo "Jenkins siap di ${JENKINS_URL}"
