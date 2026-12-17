#!/usr/bin/env bash
# delete-rolebindings-managed.sh - Hapus semua ConfluentRoleBinding yang dikelola
# job RBAC (non internal-*). Binding internal-* buatan operator tetap.
# KafkaRestClass default tidak disentuh.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"
# shellcheck source=/dev/null
. "${ENVFILE:-${PROJECT_DIR}/.env.permata}"

internal_count() {
  kubectl -n "${NAMESPACE}" get confluentrolebinding \
    -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' \
    | grep -c '^internal-' || true
}

INTERNAL_BEFORE=$(internal_count)

for N in $(kubectl -n "${NAMESPACE}" get confluentrolebinding \
    -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' \
    | grep -v '^internal-' || true); do
  kubectl -n "${NAMESPACE}" delete confluentrolebinding "${N}" \
    --ignore-not-found --wait=true --timeout=120s >/dev/null
  echo "Hapus binding non-internal: ${N}"
done

SISA=$(kubectl -n "${NAMESPACE}" get confluentrolebinding \
  -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' \
  | grep -cv '^internal-' || true)
[ "${SISA}" -eq 0 ] || { echo "GAGAL: ${SISA} binding non-internal masih ada"; exit 1; }

INTERNAL_AFTER=$(internal_count)
[ "${INTERNAL_AFTER}" -eq "${INTERNAL_BEFORE}" ] || {
  echo "GAGAL: binding internal-* berubah ${INTERNAL_BEFORE} -> ${INTERNAL_AFTER}"; exit 1; }

# KafkaRestClass default dirujuk ControlCenter; pastikan tidak ikut hilang.
kubectl -n "${NAMESPACE}" get kafkarestclass default >/dev/null \
  || { echo "GAGAL: KafkaRestClass default tidak ada"; exit 1; }

echo "RBAC DELETE OK: binding non-internal dihapus, ${INTERNAL_AFTER} binding internal-* tetap."
