#!/usr/bin/env bash
# sync-pipeline-repo.sh - Salin definisi pipeline ke bare Git repo lokal di PVC.
# Dipakai hanya untuk repo pipeline lokal/lab; job GitLab memakai checkout HTTPS dari GitLab.
# Repo hanya memuat Jenkinsfile, bukan aset atau sertifikat.
set -euo pipefail

PROJECT_DIR="${1:-/opt/confluent-permata}"

# Sisa .env.permata lama di PVC memuat kredensial. Pipeline baru menghapusnya,
# baris ini hanya mengamankan bila file itu masih ada.
[ -f "${PROJECT_DIR}/.env.permata" ] && chmod 600 "${PROJECT_DIR}/.env.permata"
ROOT="${PROJECT_DIR}/pipeline-repo"
BARE="${ROOT}/confluent-permata.git"
WORK="${ROOT}/work"

mkdir -p "${WORK}/jenkins"
[ -d "${BARE}" ] || git init --bare --initial-branch=master "${BARE}"
if [ ! -d "${WORK}/.git" ]; then
  git init --initial-branch=master "${WORK}" >/dev/null
  git -C "${WORK}" remote add origin "${BARE}"
fi
git config --global --add safe.directory "${WORK}" 2>/dev/null || true
git config --global --add safe.directory "${BARE}" 2>/dev/null || true

for F in jenkins/Jenkinsfile-traefik-dev-deploy \
         jenkins/Jenkinsfile-traefik-dev-teardown \
         jenkins/Jenkinsfile-dev-seed \
         jenkins/Jenkinsfile-confluent-dev-deploy \
         jenkins/Jenkinsfile-confluent-dev-teardown \
         jenkins/Jenkinsfile-confluent-dev-functional-testing \
         jenkins/Jenkinsfile-confluent-dev-rbac \
         jenkins/Jenkinsfile-confluent-pre-deployment-checklist \
         jenkins/Jenkinsfile-confluent-dev-monitoring-deploy \
         jenkins/Jenkinsfile-confluent-dev-monitoring-teardown; do

  [ -f "${PROJECT_DIR}/${F}" ] || { echo "GAGAL: ${PROJECT_DIR}/${F} tidak ada" >&2; exit 1; }
  install -m 644 "${PROJECT_DIR}/${F}" "${WORK}/${F}"
done

git -C "${WORK}" config user.email "pipeline@permata.local"
git -C "${WORK}" config user.name "Pipeline Sync"
git -C "${WORK}" add -A
if ! git -C "${WORK}" diff --cached --quiet; then
  git -C "${WORK}" commit -q -m "sync: pipeline definitions $(date -u +%Y%m%dT%H%M%SZ)"
  git -C "${WORK}" push -q -f origin master
  echo "Pipeline repo diperbarui."
else
  echo "Pipeline repo sudah mutakhir."
fi
git -C "${WORK}" rev-parse HEAD
