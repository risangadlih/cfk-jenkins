#!/usr/bin/env bash
# delete-rolebindings-managed.sh - Hapus 15 ConfluentRoleBinding yang dikelola
# job RBAC, nama diambil dari crds/rbac-rolebindings.yaml.template.
# Binding internal-* (operator) dan -ftest- (job functional) tidak disentuh.
# KafkaRestClass default tidak disentuh.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"
# shellcheck source=/dev/null
ENV_FILE="${ENVFILE:-${PROJECT_DIR}/env/.env.dev}"
[ -f "${ENV_FILE}" ] || { echo "GAGAL: ${ENV_FILE} tidak ada. Salin env/.env.dev.template lalu isi."; exit 1; }
. "${ENV_FILE}"

TPL="${PROJECT_DIR}/crds/rbac-rolebindings.yaml.template"
[ -s "${TPL}" ] || { echo "GAGAL: ${TPL} tidak ada"; exit 1; }
MANAGED=$(grep '^  name:' "${TPL}" | awk '{print $2}')
[ -n "${MANAGED}" ] || { echo "GAGAL: daftar binding terkelola kosong"; exit 1; }
MANAGED_COUNT=$(printf '%s\n' ${MANAGED} | wc -l)

names() {
  kubectl -n "${NAMESPACE}" get confluentrolebinding \
    -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}'
}
internal_count() { names | grep -c '^internal-' || true; }
ftest_count() { names | grep -c 'ftest' || true; }

INTERNAL_BEFORE=$(internal_count)
FTEST_BEFORE=$(ftest_count)
[ "${FTEST_BEFORE}" -eq 0 ] || {
  echo "GAGAL: ${FTEST_BEFORE} binding -ftest- masih ada; jalankan confluent-dev-functional-testing mode DELETE dulu"
  exit 1; }

for N in ${MANAGED}; do
  kubectl -n "${NAMESPACE}" delete confluentrolebinding "${N}" \
    --ignore-not-found --wait=true --timeout=120s >/dev/null
  echo "Hapus binding terkelola: ${N}"
done

SISA=0
for N in ${MANAGED}; do
  if kubectl -n "${NAMESPACE}" get confluentrolebinding "${N}" \
      --ignore-not-found -o name 2>/dev/null | grep -q .; then
    SISA=$((SISA + 1))
  fi
done
[ "${SISA}" -eq 0 ] || { echo "GAGAL: ${SISA} binding terkelola masih ada"; exit 1; }

INTERNAL_AFTER=$(internal_count)
FTEST_AFTER=$(ftest_count)
[ "${INTERNAL_AFTER}" -eq "${INTERNAL_BEFORE}" ] || {
  echo "GAGAL: binding internal-* berubah ${INTERNAL_BEFORE} -> ${INTERNAL_AFTER}"; exit 1; }
[ "${FTEST_AFTER}" -eq "${FTEST_BEFORE}" ] || {
  echo "GAGAL: binding -ftest- berubah ${FTEST_BEFORE} -> ${FTEST_AFTER}"; exit 1; }

# KafkaRestClass default dirujuk ControlCenter; pastikan tidak ikut hilang.
kubectl -n "${NAMESPACE}" get kafkarestclass default >/dev/null \
  || { echo "GAGAL: KafkaRestClass default tidak ada"; exit 1; }

echo "RBAC DELETE OK: ${MANAGED_COUNT} binding terkelola dihapus, ${INTERNAL_AFTER} internal-* dan ${FTEST_AFTER} ftest tetap."
