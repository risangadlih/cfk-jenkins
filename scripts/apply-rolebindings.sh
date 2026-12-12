#!/usr/bin/env bash
# apply-rolebindings.sh - Terapkan ConfluentRoleBinding secara idempoten.
# Binding dengan scope berubah tidak bisa di-update operator; binding berstatus
# ERROR dihapus lalu dibuat ulang. Loop kedua memastikan semua CREATED.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"
# shellcheck source=/dev/null
. "${ENVFILE:-${PROJECT_DIR}/.env.permata}"

RB="${PROJECT_DIR}/crds/rbac-rolebindings.yaml"
[ -s "${RB}" ] || { echo "GAGAL: ${RB} tidak ada"; exit 1; }
export KAFKA_CLUSTER_ID="$(kubectl -n "${NAMESPACE}" get kafka kafka -o jsonpath='{.status.clusterID}')"
[ -n "${KAFKA_CLUSTER_ID}" ] || { echo "GAGAL: KAFKA_CLUSTER_ID kosong"; exit 1; }

delete_errors() {
  local N
  for N in $(kubectl -n "${NAMESPACE}" get confluentrolebinding \
      -o jsonpath='{range .items[?(@.status.state=="ERROR")]}{.metadata.name}{"\n"}{end}'); do
    echo "Hapus binding ERROR: ${N}"
    kubectl -n "${NAMESPACE}" delete confluentrolebinding "${N}" --wait=true --timeout=120s || true
  done
}

# Binding scope C3 pernah berubah. Hapus dulu agar operator tidak mencoba
# update scope yang ditolak MDS dengan pesan "forbidden to update scope".
# Mencakup c3-* dan c3-mtls-* (principal mTLS Control Center).
delete_c3() {
  local N
  for N in $(kubectl -n "${NAMESPACE}" get confluentrolebinding \
      -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' | grep '^c3-'); do
    kubectl -n "${NAMESPACE}" delete confluentrolebinding "${N}" \
      --ignore-not-found --wait=true --timeout=120s >/dev/null 2>&1 || true
  done
}

for PASS in 1 2; do
  delete_errors
  delete_c3
  envsubst < "${RB}" | kubectl apply -f - --dry-run=server
  envsubst < "${RB}" | kubectl apply -f -
  sleep 8
done

for i in $(seq 1 36); do
  TOTAL=$(kubectl -n "${NAMESPACE}" get confluentrolebinding --no-headers 2>/dev/null | wc -l)
  CREATED=$(kubectl -n "${NAMESPACE}" get confluentrolebinding --no-headers \
    -o custom-columns=S:.status.state | grep -c CREATED || true)
  echo "rolebinding CREATED=${CREATED}/${TOTAL} (coba ${i}/36)"
  if [ "${TOTAL}" -gt 0 ] && [ "${CREATED}" -eq "${TOTAL}" ]; then
    echo "RBAC OK: semua rolebinding CREATED."
    exit 0
  fi
  sleep 10
done

echo "GAGAL: rolebinding belum semua CREATED"
kubectl -n "${NAMESPACE}" get confluentrolebinding \
  -o custom-columns=NAME:.metadata.name,STATE:.status.state,ROLE:.spec.role
exit 1
