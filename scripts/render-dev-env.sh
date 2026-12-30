#!/usr/bin/env bash
# render-dev-env.sh - Rakit envfile dari credential dev-secrets-env dan template non-rahasia.
set -euo pipefail

PROJECT_DIR="${PROJECT_DIR:-/opt/confluent-permata}"
REPO_DIR="${REPO_DIR:-$(pwd)}"
ENVFILE="${ENVFILE:-${REPO_DIR}/env/.env.dev}"
DEV_SECRETS="${DEV_SECRETS:-}"
TPL="${REPO_DIR}/env/.env.dev.template"
SECRET_KEYS='REGISTRY_PASS|TRAEFIK_DASHBOARD_PASS'

[ -f "${TPL}" ] || { echo "GAGAL: ${TPL} tidak ada"; exit 1; }
[ -n "${DEV_SECRETS}" ] && [ -f "${DEV_SECRETS}" ] || { echo "GAGAL: credential dev-secrets-env kosong"; exit 1; }

umask 077
NSEC=$(grep -cE "^export (${SECRET_KEYS})=" "${DEV_SECRETS}" || true)
[ "${NSEC}" -eq 2 ] || { echo "GAGAL: credential dev-secrets-env berisi ${NSEC} baris rahasia, harus 2. Unggah berkas dev-secrets.env berisi 2 baris export."; exit 1; }

{ cat "${DEV_SECRETS}"; grep -vE "^export (${SECRET_KEYS})=" "${TPL}"; } > "${ENVFILE}"
chmod 600 "${ENVFILE}"

if grep -qE '<[A-Za-z0-9_-]+>$' "${ENVFILE}"; then
  echo "GAGAL: envfile memuat placeholder"; exit 1
fi

echo "Envfile dirakit: $(grep -c '^export ' "${ENVFILE}") variabel"
