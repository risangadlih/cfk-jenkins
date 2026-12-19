#!/bin/sh
# functional-test.sh - Functional test suite Confluent Platform (RBAC/MDS token).
# Jalankan dari pod yang punya curl + akses DNS svc cluster (mis. test-client).
# Sumber: runbook Section 7.x. Prasyarat: rolebinding cluster-scope CREATED
# (crds/rbac-rolebindings.yaml + rbac-ftest-rolebindings.yaml) dan MDS Kafka Ready.
#
# Alur token MDS CP 8.x: GET /security/1.0/authenticate dengan Basic auth
# → {"auth_token": "<jwt>"}. BUKAN POST/grant_type; field access_token kosong.

set -u
NS="${NAMESPACE:-confluent-dev}"
MDS="${MDS_URL:-https://kafka.${NS}.svc.cluster.local:8090}"
SR="${SR_URL:-https://schemaregistry.${NS}.svc.cluster.local:8081}"
CT="${CONNECT_URL:-https://connect.${NS}.svc.cluster.local:8083}"
KS="${KSQL_URL:-https://ksqldb.${NS}.svc.cluster.local:8088}"
C3="${C3_URL:-https://controlcenter.${NS}.svc.cluster.local:9021}"

U_SR="${SR_CLIENT_USER:?SR_CLIENT_USER wajib diisi}"
U_CT="${CONNECT_CLIENT_USER:?CONNECT_CLIENT_USER wajib diisi}"
U_KS="${KSQL_CLIENT_USER:?KSQL_CLIENT_USER wajib diisi}"
U_C3="${C3_CLIENT_USER:?C3_CLIENT_USER wajib diisi}"
P_MDS="${MDS_ADMIN_PASS:?MDS_ADMIN_PASS wajib diisi}"
P_SR="${SR_CLIENT_PASS:?SR_CLIENT_PASS wajib diisi}"
P_CT="${CONNECT_CLIENT_PASS:?CONNECT_CLIENT_PASS wajib diisi}"
P_KS="${KSQL_CLIENT_PASS:?KSQL_CLIENT_PASS wajib diisi}"
P_C3="${C3_CLIENT_PASS:?C3_CLIENT_PASS wajib diisi}"

# TLS server diverifikasi CA; client cert tidak wajib (diuji: tanpa cert tetap
# sampai HTTP 401, bukan gagal handshake). Hanya cacerts.pem yang dipasang.
CURL="curl -s --cacert /certs/cacerts.pem --connect-timeout 10 --max-time 30"

PASS=0
FAIL=0
ok()   { echo "PASS: $1"; PASS=$((PASS+1)); }
bad()  { echo "FAIL: $1"; FAIL=$((FAIL+1)); }

tok() { # $1=user $2=password
  ${CURL} -u "$1:$2" "${MDS}/security/1.0/authenticate" \
    | grep -o '"auth_token":"[^"]*"' | cut -d'"' -f4
}

echo "================ FUNCTIONAL TEST: MDS token ================"
T_SR=$(tok "${U_SR}" "${P_SR}"); [ -n "$T_SR" ] && ok "token ${U_SR}" || bad "token ${U_SR}"
T_CT=$(tok "${U_CT}" "${P_CT}"); [ -n "$T_CT" ] && ok "token ${U_CT}" || bad "token ${U_CT}"
T_KS=$(tok "${U_KS}" "${P_KS}"); [ -n "$T_KS" ] && ok "token ${U_KS}" || bad "token ${U_KS}"
T_C3=$(tok "${U_C3}" "${P_C3}"); [ -n "$T_C3" ] && ok "token ${U_C3}" || bad "token ${U_C3}"

echo "================ TEST SR: subject CRUD ================"
SUBJ="ftest-value"
R=$(${CURL} -H "Authorization: Bearer $T_SR" -X POST -H "Content-Type: application/vnd.schemaregistry.v1+json" \
  -d '{"schemaType":"AVRO","schema":"{\"type\":\"record\",\"name\":\"Ftest\",\"fields\":[{\"name\":\"id\",\"type\":\"int\"}]}"}' \
  "${SR}/subjects/${SUBJ}/versions")
echo "$R" | grep -q '"id"' && ok "SR register schema (id terekam)" || bad "SR register: $R"
${CURL} -H "Authorization: Bearer $T_SR" "${SR}/subjects/${SUBJ}/versions/latest" | grep -q 'Ftest' \
  && ok "SR read schema" || bad "SR read schema"
${CURL} -H "Authorization: Bearer $T_SR" "${SR}/subjects" | grep -q "$SUBJ" \
  && ok "SR list subjects memuat ftest-value" || bad "SR list subjects"

echo "================ TEST CONNECT: lifecycle connector ================"
# Cleanup idempoten untuk re-run (chaos cycle); tunggu connector benar-benar hilang.
for _ in $(seq 1 30); do
  C=$(${CURL} -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $T_CT" \
    -X DELETE "${CT}/connectors/ftest-datagen" 2>/dev/null || true)
  [ "$C" = "404" ] && break
  sleep 1
done
${CURL} -H "Authorization: Bearer $T_CT" "${CT}/connector-plugins" | grep -q DatagenConnector \
  && ok "Connect plugins memuat DatagenConnector" || bad "Connect plugins"
R=$(${CURL} -H "Authorization: Bearer $T_CT" -X POST -H "Content-Type: application/json" \
  -d '{"name":"ftest-datagen","config":{"connector.class":"io.confluent.kafka.connect.datagen.DatagenConnector","kafka.topic":"ftest-orders","max.interval":"100","tasks.max":"1","key.converter":"org.apache.kafka.connect.storage.StringConverter","value.converter":"org.apache.kafka.connect.json.JsonConverter","value.converter.schemas.enable":"false","iterations":"-1","schema.string":"{\"type\":\"record\",\"name\":\"pagers\",\"fields\":[{\"name\":\"pager_id\",\"type\":\"long\"},{\"name\":\"user_id\",\"type\":\"string\"},{\"name\":\"summary\",\"type\":\"string\"}]}"}}' \
  "${CT}/connectors")
echo "$R" | grep -q '"name":"ftest-datagen"' && ok "Connect create connector" || bad "Connect create: $R"
# Connector RUNNING saja tidak cukup - task bisa FAILED (mis. skema datagen salah).
# Ganti sleep tetap dengan polling singkat: berhenti saat RUNNING atau FAILED.
ST=
for _ in $(seq 1 30); do
  ST=$(${CURL} -H "Authorization: Bearer $T_CT" "${CT}/connectors/ftest-datagen/status")
  echo "$ST" | grep -q '"tasks":\[{"id":0,"state":"RUNNING"' && break
  echo "$ST" | grep -q '"state":"FAILED"' && break
  sleep 2
done
echo "$ST" | grep -q '"tasks":\[{"id":0,"state":"RUNNING"' && ok "Connector task RUNNING" || { echo "$ST" | head -c 300; echo; bad "Connector task status: $ST"; }

echo "================ TEST KSQLDB: stream + query ================"
R=$(${CURL} -H "Authorization: Bearer $T_KS" -H "Content-Type: application/vnd.ksql.v1+json" \
  -d '{"ksql":"CREATE STREAM IF NOT EXISTS FTEST_ORDERS (PAGER_ID BIGINT, USER_ID VARCHAR, SUMMARY VARCHAR) WITH (KAFKA_TOPIC='\''ftest-orders'\'', VALUE_FORMAT='\''JSON'\'', PARTITIONS=2, REPLICAS=3);","streamsProperties":{}}' \
  "${KS}/ksql")
echo "$R" | grep -qiE 'Stream created|already' && ok "ksqlDB CREATE STREAM" || bad "ksqlDB create: $R"
# SELECT/PRINT di CP 8.x HANYA lewat WebSocket /query (/query-json dihapus → 404).
# Di-suite in-pod ini tidak ada klien WS, maka langkah diverifikasi memakai
# ksql CLI bawaan image (exec ke pod ksqldb-0) dari host - lihat
# tests/run-functional-test.sh. Dalam suite skip bila KSQL_WS_CHECKED=1.
if [ "${KSQL_WS_CHECKED:-0}" = "1" ]; then
  ok "ksqlDB SELECT EMIT CHANGES (via ksql CLI/WS, dicek host wrapper)"
else
  echo "SKIP: ksqlDB SELECT - jalankan tests/run-functional-test.sh dari host"
fi

echo "================ TEST C3: UI + backend ================"
${CURL} -o /dev/null -w "%{http_code}" "${C3}/" | grep -q 200 && ok "C3 UI HTTP 200" || bad "C3 UI"
${CURL} -H "Authorization: Bearer $T_C3" "${C3}/2.0/clusters/connect" | grep -q clusterId \
  && ok "C3 melihat cluster Connect" || bad "C3 cluster Connect"

echo "================ RINGKASAN ================"
echo "PASS=${PASS} FAIL=${FAIL}"
[ "${FAIL}" -eq 0 ] || exit 1
