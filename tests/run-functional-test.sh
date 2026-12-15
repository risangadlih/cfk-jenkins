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
. "${ENVFILE:-${PROJECT_DIR}/.env.permata}"
NS="${NAMESPACE}"
KSQ_POD="${KSQL_POD:-ksqldb-0}"
KSQL_USER="${KSQL_CLIENT_USER:?KSQL_CLIENT_USER wajib diisi di .env.permata}"
KSQL_PASS="${KSQL_CLIENT_PASS:?KSQL_CLIENT_PASS wajib diisi di .env.permata}"
KS_URL="https://ksqldb.${NS}.svc.cluster.local:8088"

echo "### 1/3 Siapkan ksql CLI config di ${KSQ_POD} (selalu ditulis ulang)"
kubectl -n "${NS}" exec "${KSQ_POD}" -c ksqldb -- sh -c '
  PW=$(grep -o "jksPassword=.*" /mnt/sslcerts/jksPassword.txt | cut -d= -f2)
  cat > /tmp/cli.properties <<EOF
ssl.truststore.location=/mnt/sslcerts/truststore.p12
ssl.truststore.password=${PW}
ssl.truststore.type=PKCS12
ssl.keystore.location=/mnt/sslcerts/keystore.p12
ssl.keystore.password=${PW}
ssl.keystore.type=PKCS12
EOF'

echo "### 2/3 Suite in-pod (test-client)"
kubectl -n "${NS}" cp "${SCRIPT_DIR}/functional-test.sh" test-client:/tmp/functional-test.sh
SUITE_RC=0
SUITE_OUT=$(kubectl -n "${NS}" exec test-client -- env \
  MDS_ADMIN_PASS="${MDS_ADMIN_PASS:?}" \
  SR_CLIENT_USER="${SR_CLIENT_USER:?}" SR_CLIENT_PASS="${SR_CLIENT_PASS:?}" \
  CONNECT_CLIENT_USER="${CONNECT_CLIENT_USER:?}" CONNECT_CLIENT_PASS="${CONNECT_CLIENT_PASS:?}" \
  KSQL_CLIENT_USER="${KSQL_CLIENT_USER:?}" KSQL_CLIENT_PASS="${KSQL_CLIENT_PASS:?}" \
  C3_CLIENT_USER="${C3_CLIENT_USER:?}" C3_CLIENT_PASS="${C3_CLIENT_PASS:?}" \
  sh /tmp/functional-test.sh) || SUITE_RC=$?
echo "${SUITE_OUT}"
PASS=$(echo "${SUITE_OUT}" | sed -n 's/^PASS=\([0-9]*\) FAIL=.*/\1/p')
FAIL=$(echo "${SUITE_OUT}" | sed -n 's/^PASS=[0-9]* FAIL=\([0-9]*\)/\1/p')
PASS=${PASS:-0}; FAIL=${FAIL:-0}

echo "### 2b/3 RBAC rolebinding (dari host, pakai kubectl)"
RBN=$(kubectl -n "${NS}" get confluentrolebinding --no-headers -o custom-columns=ST:.status.state 2>/dev/null | grep -c CREATED || true)
if [ "${RBN}" -ge 4 ]; then
  echo "PASS: RBAC rolebinding CREATED (${RBN})"
  PASS=$((PASS+1))
else
  echo "FAIL: RBAC rolebinding tervalidasi: ${RBN}"
  FAIL=$((FAIL+1))
fi

echo "### 3/3 ksqlDB SELECT via WebSocket (ksql CLI di ${KSQ_POD})"
WS_RC=0
WS_OUT=$(kubectl -n "${NS}" exec "${KSQ_POD}" -c ksqldb -- env \
  KSQL_USER="${KSQL_USER}" KSQL_PASS="${KSQL_PASS}" KS_URL="${KS_URL}" \
  sh -c 'timeout 110 ksql --config-file /tmp/cli.properties -u "$KSQL_USER" -p "$KSQL_PASS" --output JSON --query-timeout 90000 -e "SELECT PAGER_ID, USER_ID, SUMMARY FROM FTEST_ORDERS EMIT CHANGES LIMIT 3;" -- "$KS_URL"' 2>/dev/null) || WS_RC=$?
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
