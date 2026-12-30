#!/usr/bin/env bash
# run-functional-test.sh - Runner host untuk functional suite + ksqlDB WS check.
# Suite in-pod (functional-test.sh) tidak punya klien WebSocket; SELECT EMIT
# CHANGES di CP 8.x hanya bisa lewat WS /query. Checker ini menjalankan ksql
# CLI bawaan image ksqldb (exec ke pod) yang menangani WS secara internal.
#
# Pemakaian: bash tests/run-functional-test.sh   (dari project dir, butuh kubectl)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"
# shellcheck source=/dev/null
ENV_FILE="${ENVFILE:-${PROJECT_DIR}/env/.env.dev}"
[ -f "${ENV_FILE}" ] || { echo "GAGAL: ${ENV_FILE} tidak ada. Salin env/.env.dev.template lalu isi."; exit 1; }
. "${ENV_FILE}"
NS="${NAMESPACE}"
KSQ_POD="${KSQL_POD:-ksqldb-0}"
KSQL_USER="${RBAC_PRINCIPAL:-cflt_adm}"
KSQL_PASS="${NEXUS_PASS:?NEXUS_PASS wajib diisi di env/.env.dev}"
KS_URL="https://ksqldb.${NS}.svc.cluster.local:8088"

echo "### 1/3 Siapkan ksql CLI config di ${KSQ_POD} (selalu ditulis ulang)"
kubectl -n "${NS}" exec "${KSQ_POD}" -c ksqldb -- sh -c '
  umask 077
  PW=$(grep -o "jksPassword=.*" /mnt/sslcerts/jksPassword.txt | cut -d= -f2)
  cat > /tmp/cli.properties <<EOF
ssl.truststore.location=/mnt/sslcerts/truststore.p12
ssl.truststore.password=${PW}
ssl.truststore.type=PKCS12
ssl.keystore.location=/mnt/sslcerts/keystore.p12
ssl.keystore.password=${PW}
ssl.keystore.type=PKCS12
EOF
  chmod 600 /tmp/cli.properties'
cleanup_cli() { kubectl -n "${NS}" exec "${KSQ_POD}" -c ksqldb -- rm -f /tmp/cli.properties >/dev/null 2>&1 || true; }
trap cleanup_cli EXIT

echo "### 2/3 Suite in-pod (test-client)"
kubectl -n "${NS}" cp "${SCRIPT_DIR}/functional-test.sh" test-client:/tmp/functional-test.sh
SUITE_RC=0
# Rahasia dikirim lewat stdin, bukan argumen proses kubectl exec.
SUITE_OUT=$(printf '%s\n' \
  "${RBAC_PRINCIPAL:-cflt_adm}" "${NEXUS_PASS:?}" \
  | kubectl -n "${NS}" exec -i test-client -- sh -c '
  IFS= read -r RBAC_PRINCIPAL; export RBAC_PRINCIPAL
  IFS= read -r NEXUS_PASS; export NEXUS_PASS
  sh /tmp/functional-test.sh') || SUITE_RC=$?
echo "${SUITE_OUT}"
SUMMARY=$(echo "${SUITE_OUT}" | sed -n 's/^\(PASS=[0-9]* FAIL=[0-9]*\).*/\1/p')
PASS=$(echo "${SUITE_OUT}" | sed -n 's/^PASS=\([0-9]*\) FAIL=.*/\1/p')
FAIL=$(echo "${SUITE_OUT}" | sed -n 's/^PASS=[0-9]* FAIL=\([0-9]*\)/\1/p')
PASS=${PASS:-0}; FAIL=${FAIL:-0}
[ -n "${SUMMARY}" ] || { echo "FAIL: ringkasan suite tidak ditemukan"; FAIL=$((FAIL+1)); }
[ "${PASS}" -gt 0 ] || { echo "FAIL: suite tidak melaporkan cek PASS"; FAIL=$((FAIL+1)); }
[ "${SUITE_RC}" -eq 0 ] || { echo "FAIL: suite rc=${SUITE_RC}"; FAIL=$((FAIL+1)); }

echo "### 2b/3 RBAC rolebinding ftest (dari host, pakai kubectl)"
RB_PRINCIPAL="${RBAC_PRINCIPAL:-cflt_adm}"
RB_BAD=0
for B in sr-ftest-devwrite-subject sr-ftest-devread-subject sr-ftest-resourceowner-subject \
         connect-ftest-resourceowner connect-ftest-devmanage connect-ftest-devwrite connect-ftest-devread \
         ksql-ftest-devmanage ksql-ftest-devwrite ksql-ftest-devread; do
  STATE=$(kubectl -n "${NS}" get confluentrolebinding "${B}" \
    -o jsonpath='{.spec.principal.name}/{.status.state}' 2>/dev/null || true)
  if [ "${STATE}" = "${RB_PRINCIPAL}/CREATED" ]; then
    echo "OK: ${B} ${STATE}"
  else
    echo "FAIL: ${B} ${STATE:-TIDAK ADA}"
    RB_BAD=$((RB_BAD+1))
  fi
done
if [ "${RB_BAD}" -eq 0 ]; then
  echo "PASS: 10 rolebinding ftest CREATED principal ${RB_PRINCIPAL}"
  PASS=$((PASS+1))
else
  echo "FAIL: ${RB_BAD} rolebinding ftest tidak siap"
  FAIL=$((FAIL+1))
fi

echo "### 3/3 ksqlDB SELECT via WebSocket (ksql CLI di ${KSQ_POD})"
WS_RC=0
WS_OUT=$(printf '%s\n%s\n' "${KSQL_USER}" "${KSQL_PASS}" \
  | kubectl -n "${NS}" exec -i "${KSQ_POD}" -c ksqldb -- env KS_URL="${KS_URL}" sh -c '
  IFS= read -r KSQL_USER; IFS= read -r KSQL_PASS
  timeout 110 ksql --config-file /tmp/cli.properties -u "$KSQL_USER" -p "$KSQL_PASS" --output JSON --query-timeout 90000 -e "SELECT PAGER_ID, USER_ID, SUMMARY FROM FTEST_ORDERS EMIT CHANGES LIMIT 3;" -- "$KS_URL"' 2>/dev/null) || WS_RC=$?
if echo "${WS_OUT}" | grep -q '"columns"' && echo "${WS_OUT}" | grep -q 'Limit Reached'; then
  ROWS=$(echo "${WS_OUT}" | grep -c '"columns"')
  echo "PASS: ksqlDB SELECT EMIT CHANGES (${ROWS} baris via WS)"
  PASS=$((PASS+1))
else
  echo "FAIL: ksqlDB SELECT (rc=${WS_RC}):"
  echo "${WS_OUT}" | tail -c 400
  FAIL=$((FAIL+1))
fi

echo "================ RINGKASAN (suite + WS check) ================"
echo "PASS=${PASS} FAIL=${FAIL} (suite_rc=${SUITE_RC})"
[ "${FAIL}" -eq 0 ] || exit 1
