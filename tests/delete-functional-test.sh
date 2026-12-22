#!/bin/sh
# delete-functional-test.sh - Bersihkan artifak suite fungsional (in-pod test-client).
# Hapus connector ftest-datagen, stream FTEST_ORDERS + topik ftest-orders,
# dan subject SR ftest-value. Rolebinding ftest dihapus scripts/delete-rolebindings-ftest.sh.
# Idempoten: objek yang sudah tidak ada tidak dianggap gagal.
# Jalankan dari pod yang punya curl + akses DNS svc cluster (test-client).

set -u
NS="${NAMESPACE:-confluent-dev}"
MDS="${MDS_URL:-https://kafka.${NS}.svc.cluster.local:8090}"
SR="${SR_URL:-https://schemaregistry.${NS}.svc.cluster.local:8081}"
CT="${CONNECT_URL:-https://connect.${NS}.svc.cluster.local:8083}"
KS="${KSQL_URL:-https://ksqldb.${NS}.svc.cluster.local:8088}"

U_SR="${SR_CLIENT_USER:?SR_CLIENT_USER wajib diisi}"
U_CT="${CONNECT_CLIENT_USER:?CONNECT_CLIENT_USER wajib diisi}"
U_KS="${KSQL_CLIENT_USER:?KSQL_CLIENT_USER wajib diisi}"
P_SR="${SR_CLIENT_PASS:?SR_CLIENT_PASS wajib diisi}"
P_CT="${CONNECT_CLIENT_PASS:?CONNECT_CLIENT_PASS wajib diisi}"
P_KS="${KSQL_CLIENT_PASS:?KSQL_CLIENT_PASS wajib diisi}"

# TLS server diverifikasi CA; client cert tidak wajib. Hanya cacerts.pem dipasang.
CURL="curl -s --cacert /certs/cacerts.pem --connect-timeout 10 --max-time 30"

PASS=0
FAIL=0
ok()  { echo "PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "FAIL: $1"; FAIL=$((FAIL+1)); }

tok() { # $1=user $2=password
  ${CURL} -u "$1:$2" "${MDS}/security/1.0/authenticate" \
    | grep -o '"auth_token":"[^"]*"' | cut -d'"' -f4
}

# Cek nama di respons JSON array/objek ksqlDB (toleran spasi).
has_name() { echo "$1" | grep -qE "\"name\"[[:space:]]*:[[:space:]]*\"$2\""; }
# Respons daftar valid: tidak kosong dan bukan pesan error ksqlDB.
list_valid() { [ -n "$1" ] && ! echo "$1" | grep -qiE '"error_code"|"message"'; }

ksql_req() { # $1=statement
  ${CURL} -H "Authorization: Bearer $T_KS" -H "Content-Type: application/vnd.ksql.v1+json" \
    -d "{\"ksql\":\"$1\",\"streamsProperties\":{}}" "${KS}/ksql"
}

echo "================ FUNCTIONAL DELETE: MDS token ================"
T_SR=$(tok "${U_SR}" "${P_SR}"); [ -n "$T_SR" ] && ok "token ${U_SR}" || bad "token ${U_SR}"
T_CT=$(tok "${U_CT}" "${P_CT}"); [ -n "$T_CT" ] && ok "token ${U_CT}" || bad "token ${U_CT}"
T_KS=$(tok "${U_KS}" "${P_KS}"); [ -n "$T_KS" ] && ok "token ${U_KS}" || bad "token ${U_KS}"

echo "================ DELETE Connect: connector ftest-datagen ================"
CODE=$(${CURL} -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $T_CT" \
  -X DELETE "${CT}/connectors/ftest-datagen" || true)
case "${CODE}" in
  200|204|404) ok "Connect DELETE connector ftest-datagen (HTTP ${CODE})" ;;
  403) bad "Connect DELETE connector ftest-datagen: tidak berizin (HTTP 403)" ;;
  *) bad "Connect DELETE connector ftest-datagen (HTTP ${CODE})" ;;
esac
GONE=0
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30; do
  CODE=$(${CURL} -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $T_CT" \
    "${CT}/connectors/ftest-datagen" || true)
  [ "${CODE}" = "404" ] && { GONE=1; break; }
  sleep 2
done
[ "${GONE}" -eq 1 ] && ok "connector ftest-datagen hilang" || {
  [ "${CODE}" = "403" ] && bad "connector ftest-datagen tidak bisa diverifikasi: tidak berizin (HTTP 403)" \
    || bad "connector ftest-datagen masih ada (HTTP ${CODE})"
}

echo "================ DELETE ksqlDB: stream FTEST_ORDERS + topik ftest-orders ================"
STREAM_GONE=0
TOPIC_GONE=0
for ATTEMPT in 1 2 3 4; do
  R=$(ksql_req "DROP STREAM IF EXISTS FTEST_ORDERS DELETE TOPIC;")
  if echo "$R" | grep -qiE '"error_code"|error'; then
    echo "PERCOBAAN ${ATTEMPT}/4: ksqlDB DROP STREAM gagal: $R"
  else
    echo "PERCOBAAN ${ATTEMPT}/4: ksqlDB DROP STREAM dieksekusi"
  fi
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
    RS=$(ksql_req "SHOW STREAMS;")
    RT=$(ksql_req "SHOW TOPICS;")
    list_valid "$RS" && ! has_name "$RS" "FTEST_ORDERS" && STREAM_GONE=1
    list_valid "$RT" && ! has_name "$RT" "ftest-orders" && TOPIC_GONE=1
    if [ "${STREAM_GONE}" -eq 1 ] && [ "${TOPIC_GONE}" -eq 1 ]; then break; fi
    sleep 2
  done
  if [ "${STREAM_GONE}" -eq 1 ] && [ "${TOPIC_GONE}" -eq 1 ]; then break; fi
  # Timeout DELETE_TOPICS pada controller KRaft bisa pulih; ulangi statement.
  sleep 5
done
[ "${STREAM_GONE}" -eq 1 ] && ok "stream FTEST_ORDERS hilang" || bad "stream FTEST_ORDERS masih ada"
[ "${TOPIC_GONE}" -eq 1 ] && ok "topik ftest-orders hilang" || bad "topik ftest-orders masih ada"

echo "================ DELETE SR: subject ftest-value ================"
# SR mewajibkan soft delete dulu sebelum permanent delete.
CODE=$(${CURL} -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $T_SR" \
  -X DELETE "${SR}/subjects/ftest-value" || true)
case "${CODE}" in
  200|404) ok "SR DELETE subject ftest-value soft (HTTP ${CODE})" ;;
  403) bad "SR DELETE subject ftest-value soft: tidak berizin (HTTP 403)" ;;
  *) bad "SR DELETE subject ftest-value soft (HTTP ${CODE})" ;;
esac
CODE=$(${CURL} -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $T_SR" \
  -X DELETE "${SR}/subjects/ftest-value?permanent=true" || true)
case "${CODE}" in
  200|404) ok "SR DELETE subject ftest-value permanent (HTTP ${CODE})" ;;
  403) bad "SR DELETE subject ftest-value permanent: tidak berizin (HTTP 403)" ;;
  *) bad "SR DELETE subject ftest-value permanent (HTTP ${CODE})" ;;
esac
CODE=$(${CURL} -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $T_SR" \
  "${SR}/subjects/ftest-value/versions" || true)
[ "${CODE}" = "404" ] && ok "subject ftest-value hilang" || {
  [ "${CODE}" = "403" ] && bad "subject ftest-value tidak bisa diverifikasi: tidak berizin (HTTP 403)" \
    || bad "subject ftest-value masih ada (HTTP ${CODE})"
}
LIST=$(${CURL} -H "Authorization: Bearer $T_SR" "${SR}/subjects?deleted=true" || true)
if ! list_valid "$LIST"; then bad "daftar subject (deleted=true) tidak terbaca"
elif echo "$LIST" | grep -q '"ftest-value"'; then bad "daftar subject (deleted=true) masih memuat ftest-value"
else ok "daftar subject bersih dari ftest-value"; fi

echo "================ RINGKASAN DELETE ================"
echo "DELETE_PASS=${PASS} DELETE_FAIL=${FAIL}"
[ "${FAIL}" -eq 0 ] || exit 1
