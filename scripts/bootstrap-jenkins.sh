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

envsubst < "${PROJECT_DIR}/crs/jenkins-project-pvc.yaml" | kubectl apply -f -
envsubst < "${PROJECT_DIR}/values/jenkins-values.yaml" > /tmp/jenkins-values.yaml

CHART=$(ls "${PROJECT_DIR}"/assets/charts/jenkins-*.tgz | head -n 1)
[ -n "${CHART}" ] || { echo "GAGAL: chart Jenkins tidak ada"; exit 1; }

helm upgrade --install jenkins "${CHART}" \
  --namespace "${JENKINS_NAMESPACE}" \
  --set controller.image.registry="${REGISTRY}" \
  --set agent.image.registry="${REGISTRY}" \
  -f /tmp/jenkins-values.yaml

kubectl -n "${JENKINS_NAMESPACE}" rollout status statefulset/jenkins --timeout=600s
kubectl -n "${JENKINS_NAMESPACE}" get pods -o wide
echo "Jenkins siap di ${JENKINS_URL}"
