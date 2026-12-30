#!/usr/bin/env bash
# apply-rolebindings.sh - Terapkan 15 ConfluentRoleBinding secara idempoten.
# Validasi server dulu sebelum hapus apa pun. Hanya binding terkelola yang
# ERROR atau c3-* (scope C3 pernah berubah) yang dihapus lalu dibuat ulang.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"
# shellcheck source=/dev/null
ENV_FILE="${ENVFILE:-${PROJECT_DIR}/env/.env.dev}"
[ -f "${ENV_FILE}" ] || { echo "GAGAL: ${ENV_FILE} tidak ada. Salin env/.env.dev.template lalu isi."; exit 1; }
. "${ENV_FILE}"

RB="${PROJECT_DIR}/crds/rbac-rolebindings.yaml"
TPL="${PROJECT_DIR}/crds/rbac-rolebindings.yaml.template"
[ -s "${RB}" ] || { echo "GAGAL: ${RB} tidak ada"; exit 1; }
[ -s "${TPL}" ] || { echo "GAGAL: ${TPL} tidak ada"; exit 1; }
MANAGED=$(grep '^  name:' "${TPL}" | awk '{print $2}')
[ -n "${MANAGED}" ] || { echo "GAGAL: daftar binding terkelola kosong"; exit 1; }
MANAGED_COUNT=$(printf '%s\n' ${MANAGED} | wc -l)

export KAFKA_CLUSTER_ID="$(kubectl -n "${NAMESPACE}" get kafka kafka -o jsonpath='{.status.clusterID}')"
[ -n "${KAFKA_CLUSTER_ID}" ] || { echo "GAGAL: KAFKA_CLUSTER_ID kosong"; exit 1; }

internal_count() {
  kubectl -n "${NAMESPACE}" get confluentrolebinding \
    -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' \
    | grep -c '^internal-' || true
}

INTERNAL_BEFORE=$(internal_count)

# Validasi manifest sebelum menghapus binding yang masih sehat.
echo "Validasi server ${MANAGED_COUNT} binding terkelola..."
envsubst < "${RB}" | kubectl apply -f - --dry-run=server

# Binding scope C3 pernah berubah. Hapus hanya nama terkelola agar operator
# tidak mencoba update scope yang ditolak MDS ("forbidden to update scope").
# Binding ERROR terkelola juga dihapus. internal-* dan -ftest- tidak disentuh.
for N in ${MANAGED}; do
  STATE=$(kubectl -n "${NAMESPACE}" get confluentrolebinding "${N}" \
    --ignore-not-found -o jsonpath='{.status.state}' 2>/dev/null || true)
  [ -n "${STATE}" ] || continue
  if [ "${STATE}" = "ERROR" ] || [ "${N#c3-}" != "${N}" ]; then
    echo "Hapus binding ${STATE}: ${N}"
    kubectl -n "${NAMESPACE}" delete confluentrolebinding "${N}" \
      --ignore-not-found --wait=true --timeout=120s >/dev/null
  fi
done

envsubst < "${RB}" | kubectl apply -f -

READY=0
for i in $(seq 1 36); do
  CREATED=0
  for N in ${MANAGED}; do
    STATE=$(kubectl -n "${NAMESPACE}" get confluentrolebinding "${N}" \
      --ignore-not-found -o jsonpath='{.status.state}' 2>/dev/null || true)
    if [ "${STATE}" = "CREATED" ]; then CREATED=$((CREATED + 1)); fi
  done
  echo "rolebinding CREATED=${CREATED}/${MANAGED_COUNT} (coba ${i}/36)"
  if [ "${CREATED}" -eq "${MANAGED_COUNT}" ]; then READY=1; break; fi
  sleep 10
done

INTERNAL_AFTER=$(internal_count)
[ "${INTERNAL_AFTER}" -eq "${INTERNAL_BEFORE}" ] || {
  echo "GAGAL: binding internal-* berubah ${INTERNAL_BEFORE} -> ${INTERNAL_AFTER}"; exit 1; }

if [ "${READY}" -ne 1 ]; then
  echo "GAGAL: rolebinding terkelola belum semua CREATED"
  for N in ${MANAGED}; do
    kubectl -n "${NAMESPACE}" get confluentrolebinding "${N}" \
      --ignore-not-found -o custom-columns=NAME:.metadata.name,STATE:.status.state,ROLE:.spec.role 2>/dev/null || true
  done
  exit 1
fi

echo "RBAC OK: ${MANAGED_COUNT} rolebinding terkelola CREATED, ${INTERNAL_AFTER} internal-* tetap."
