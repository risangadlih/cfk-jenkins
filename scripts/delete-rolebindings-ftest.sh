#!/usr/bin/env bash
# delete-rolebindings-ftest.sh - Hapus 10 ConfluentRoleBinding uji fungsional (ftest).
# Dipakai job confluent-dev-functional-testing mode DELETE.
# Binding internal/operator dan KafkaRestClass tidak disentuh.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"
# shellcheck source=/dev/null
ENV_FILE="${ENVFILE:-${PROJECT_DIR}/env/.env.dev}"
[ -f "${ENV_FILE}" ] || { echo "GAGAL: ${ENV_FILE} tidak ada. Salin env/.env.dev.template lalu isi."; exit 1; }
. "${ENV_FILE}"

FTEST=(
  sr-ftest-devwrite-subject
  sr-ftest-devread-subject
  sr-ftest-resourceowner-subject
  connect-ftest-resourceowner
  connect-ftest-devmanage
  connect-ftest-devwrite
  connect-ftest-devread
  ksql-ftest-devmanage
  ksql-ftest-devwrite
  ksql-ftest-devread
)
[ "${#FTEST[@]}" -eq 10 ] || { echo "GAGAL: daftar ftest harus 10 nama"; exit 1; }

non_ftest_count() {
  kubectl -n "${NAMESPACE}" get confluentrolebinding \
    -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' \
    | grep -cv -- '-ftest-' || true
}

NON_FTEST_BEFORE=$(non_ftest_count)

for N in "${FTEST[@]}"; do
  kubectl -n "${NAMESPACE}" delete confluentrolebinding "${N}" \
    --ignore-not-found --wait=true --timeout=120s >/dev/null
  echo "Hapus binding ftest: ${N}"
done

SISA=$(kubectl -n "${NAMESPACE}" get confluentrolebinding \
  -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' \
  | grep -c -- '-ftest-' || true)
[ "${SISA}" -eq 0 ] || { echo "GAGAL: ${SISA} binding -ftest- masih ada"; exit 1; }

NON_FTEST_AFTER=$(non_ftest_count)
[ "${NON_FTEST_AFTER}" -eq "${NON_FTEST_BEFORE}" ] || {
  echo "GAGAL: binding non-ftest berubah ${NON_FTEST_BEFORE} -> ${NON_FTEST_AFTER}"; exit 1; }

# KafkaRestClass default dirujuk ControlCenter; pastikan tidak ikut hilang.
kubectl -n "${NAMESPACE}" get kafkarestclass default >/dev/null \
  || { echo "GAGAL: KafkaRestClass default tidak ada"; exit 1; }

echo "FUNCTIONAL RBAC DELETE OK: 10 ftest dihapus, internal tetap (${NON_FTEST_AFTER} binding non-ftest)."
