#!/usr/bin/env bash
# delete-functional-artifacts.sh - Bersihkan artifak suite fungsional dari host Jenkins.
# Siapkan test-client sementara bila perlu, jalankan tests/delete-functional-test.sh
# in-pod, bersihkan file sementara di ksqldb-0, hapus pod test-client, lalu hapus
# 10 rolebinding ftest.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"
# shellcheck source=/dev/null
ENV_FILE="${ENVFILE:-${PROJECT_DIR}/env/.env.dev}"
[ -f "${ENV_FILE}" ] || { echo "GAGAL: ${ENV_FILE} tidak ada. Salin env/.env.dev.template lalu isi."; exit 1; }
. "${ENV_FILE}"
NS="${NAMESPACE:?NAMESPACE wajib diisi}"
KSQ_POD="${KSQL_POD:-ksqldb-0}"

cleanup() {
  kubectl -n "${NS}" delete pod test-client --ignore-not-found --wait=true --timeout=120s >/dev/null 2>&1 || true
  kubectl -n "${NS}" exec "${KSQ_POD}" -c ksqldb -- rm -f /tmp/cli.properties >/dev/null 2>&1 || true
}
trap cleanup EXIT

STATE=$(kubectl -n "${NS}" get pod test-client -o jsonpath='{.status.phase}' 2>/dev/null || true)
if [ "${STATE}" != "Running" ]; then
  kubectl -n "${NS}" delete pod test-client --ignore-not-found --wait=true --timeout=120s >/dev/null 2>&1 || true
  envsubst < "${PROJECT_DIR}/crds/test-client.yaml.template" | kubectl apply -f - >/dev/null
  kubectl -n "${NS}" wait --for=condition=Ready pod/test-client --timeout=180s >/dev/null
  echo "test-client sementara siap untuk cleanup."
fi

kubectl -n "${NS}" cp "${SCRIPT_DIR}/../tests/delete-functional-test.sh" test-client:/tmp/delete-functional-test.sh
RC=0
# Rahasia dikirim lewat stdin, bukan argumen proses kubectl exec.
printf '%s\n' \
  "${RBAC_PRINCIPAL:-cflt_adm}" "${NEXUS_PASS:?}" \
  | kubectl -n "${NS}" exec -i test-client -- env NAMESPACE="${NS}" sh -c '
  IFS= read -r RBAC_PRINCIPAL; export RBAC_PRINCIPAL
  IFS= read -r NEXUS_PASS; export NEXUS_PASS
  sh /tmp/delete-functional-test.sh' || RC=$?
if [ "${RC}" -ne 0 ]; then
  echo "GAGAL: cleanup artifak fungsional gagal (rc=${RC})"
  exit "${RC}"
fi

cleanup
trap - EXIT
kubectl -n "${NS}" get pod test-client >/dev/null 2>&1 \
  && { echo "GAGAL: pod test-client masih ada setelah cleanup"; exit 1; }

# Rolebinding ftest dihapus setelah artifak, karena cleanup in-pod memakai binding ini.
bash "${SCRIPT_DIR}/delete-rolebindings-ftest.sh"
echo "FUNCTIONAL DELETE OK: connector, stream/topik, subject, pod test-client, dan rolebinding ftest bersih."
