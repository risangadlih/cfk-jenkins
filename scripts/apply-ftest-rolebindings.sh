#!/usr/bin/env bash
# apply-ftest-rolebindings.sh - Terapkan 10 ConfluentRoleBinding uji fungsional (ftest).
# Dipakai job confluent-dev-functional-testing mode RUN; binding ftest tidak
# dikelola job confluent-dev-rbac.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"
# shellcheck source=/dev/null
ENV_FILE="${ENVFILE:-${PROJECT_DIR}/env/.env.dev}"
[ -f "${ENV_FILE}" ] || { echo "GAGAL: ${ENV_FILE} tidak ada. Salin env/.env.dev.template lalu isi."; exit 1; }
. "${ENV_FILE}"

RB="${PROJECT_DIR}/crds/rbac-ftest-rolebindings.yaml"
[ -s "${RB}" ] || { echo "GAGAL: ${RB} tidak ada"; exit 1; }
export KAFKA_CLUSTER_ID="$(kubectl -n "${NAMESPACE}" get kafka kafka -o jsonpath='{.status.clusterID}')"
[ -n "${KAFKA_CLUSTER_ID}" ] || { echo "GAGAL: KAFKA_CLUSTER_ID kosong"; exit 1; }

# Binding ERROR dihapus agar operator tidak menolak scope lama.
for N in $(kubectl -n "${NAMESPACE}" get confluentrolebinding \
    -o jsonpath='{range .items[?(@.status.state=="ERROR")]}{.metadata.name}{"\n"}{end}' \
    | grep -- '-ftest-' || true); do
  echo "Hapus binding ERROR: ${N}"
  kubectl -n "${NAMESPACE}" delete confluentrolebinding "${N}" \
    --ignore-not-found --wait=true --timeout=120s >/dev/null 2>&1 || true
done

envsubst < "${RB}" | kubectl apply -f - --dry-run=server
envsubst < "${RB}" | kubectl apply -f -

for i in $(seq 1 36); do
  LIST=$(kubectl -n "${NAMESPACE}" get confluentrolebinding --no-headers \
    -o custom-columns=N:.metadata.name,S:.status.state 2>/dev/null | awk '$1 ~ /-ftest-/ || $1 ~ /^sr-ftest-/')
  TOTAL=$(printf '%s\n' "${LIST}" | grep -c . || true)
  CREATED=$(printf '%s\n' "${LIST}" | grep -c 'CREATED' || true)
  echo "rolebinding ftest CREATED=${CREATED}/${TOTAL} (coba ${i}/36)"
  if [ "${TOTAL}" -eq 10 ] && [ "${CREATED}" -eq 10 ]; then
    echo "RBAC FTEST OK: 10 rolebinding ftest CREATED."
    exit 0
  fi
  sleep 10
done

echo "GAGAL: rolebinding ftest belum semua CREATED"
kubectl -n "${NAMESPACE}" get confluentrolebinding \
  -o custom-columns=NAME:.metadata.name,STATE:.status.state,ROLE:.spec.role | grep ftest || true
exit 1
