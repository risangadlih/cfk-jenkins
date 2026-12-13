#!/usr/bin/env bash
# deploy-monitoring.sh - Pasang Prometheus dan Grafana terpisah dari C3.
# Prometheus bawaan Control Center tidak bisa dipakai Grafana (doc CFK 3.3).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"
. "${ENVFILE:-${PROJECT_DIR}/.env.permata}"

MON_NS="${MONITORING_NAMESPACE:-monitoring}"
HELM="${PROJECT_DIR}/assets/tools/helm3/helm"
CHART_PROM="${PROJECT_DIR}/assets/charts/prometheus-31.0.2.tgz"
CHART_GRAF="${PROJECT_DIR}/assets/charts/grafana-10.5.15.tgz"
WORK="${PROJECT_DIR}/work/monitoring"
mkdir -p "${WORK}"
PROM="http://prometheus-server.${MON_NS}.svc.cluster.local:9090"
GRAF="http://grafana.${MON_NS}.svc.cluster.local"

: "${GRAFANA_ADMIN_PASS:?GRAFANA_ADMIN_PASS wajib ada di envfile}"
GRAFANA_ADMIN_USER="${GRAFANA_ADMIN_USER:-admin}"

for F in "${CHART_PROM}" "${CHART_GRAF}" \
         "${PROJECT_DIR}/values/monitoring/prometheus-values.yaml" \
         "${PROJECT_DIR}/values/monitoring/grafana-values.yaml"; do
  [ -s "${F}" ] || { echo "GAGAL: ${F} tidak ada"; exit 1; }
done

kubectl create namespace "${MON_NS}" --dry-run=client -o yaml | kubectl apply -f -

# Pull secret dan kredensial Grafana di namespace monitoring.
kubectl -n "${MON_NS}" create secret docker-registry confluent-registry \
  --docker-server="${REGISTRY}" --docker-username="${REGISTRY_USER}" \
  --docker-password="${REGISTRY_PASS}" --dry-run=client -o yaml | kubectl apply -f -
kubectl -n "${MON_NS}" create secret generic grafana-admin \
  --from-literal=admin-user="${GRAFANA_ADMIN_USER}" \
  --from-literal=admin-password="${GRAFANA_ADMIN_PASS}" \
  --dry-run=client -o yaml | kubectl apply -f -
TLS_DIR="${CERT_DIR:-${PROJECT_DIR}/certs}"
if [ "${TLS_MODE:-lab-ca}" = "external-pki" ]; then
  if ! kubectl -n "${MON_NS}" get secret traefik-tls >/dev/null 2>&1; then
    test -s "${TLS_DIR}/fullchain.pem" || { echo "GAGAL: ${TLS_DIR}/fullchain.pem tidak ada"; exit 1; }
    test -s "${TLS_DIR}/privkey.pem" || { echo "GAGAL: ${TLS_DIR}/privkey.pem tidak ada"; exit 1; }
    kubectl -n "${MON_NS}" create secret tls traefik-tls \
      --cert="${TLS_DIR}/fullchain.pem" --key="${TLS_DIR}/privkey.pem" \
      --dry-run=client -o yaml | kubectl apply -f -
    echo "traefik-tls dibuat dari sertifikat platform di ${MON_NS}."
  fi
else
  kubectl -n "${MON_NS}" create secret tls traefik-tls \
    --cert="${CERT_DIR:-${PROJECT_DIR}/certs}/traefik-wildcard.crt" \
    --key="${CERT_DIR:-${PROJECT_DIR}/certs}/traefik-wildcard.key" \
    --dry-run=client -o yaml | kubectl apply -f -
fi

sed -e "s|__STORAGE_CLASS__|${STORAGE_CLASS}|g" -e "s|__NAMESPACE__|${NAMESPACE}|g" \
  "${PROJECT_DIR}/values/monitoring/prometheus-values.yaml" > "${WORK}/prometheus-values.yaml"
sed -e "s|__STORAGE_CLASS__|${STORAGE_CLASS}|g" \
  "${PROJECT_DIR}/values/monitoring/grafana-values.yaml" > "${WORK}/grafana-values.yaml"

"${HELM}" upgrade --install prometheus "${CHART_PROM}" --namespace "${MON_NS}" \
  -f "${WORK}/prometheus-values.yaml"
kubectl -n "${MON_NS}" rollout status deployment/prometheus-server --timeout=600s

# Satu ConfigMap per dashboard agar tidak melewati batas anotasi kubectl apply.
kubectl -n "${MON_NS}" delete configmap grafana-dashboards --ignore-not-found >/dev/null 2>&1 || true
for D in kafka kraftcontroller connect schemaregistry ksqldb controlcenter; do
  kubectl -n "${MON_NS}" create configmap "grafana-dashboard-${D}" \
    --from-file="${PROJECT_DIR}/assets/dashboards/confluent-platform-${D}.json" \
    --dry-run=client -o yaml | kubectl apply -f -
done

# ConfigMap dashboard upstream sudah tidak dipakai.
for K in platform kraft operator clusterlink; do
  kubectl -n "${MON_NS}" delete configmap "grafana-upstream-${K}" --ignore-not-found >/dev/null 2>&1 || true
done

"${HELM}" upgrade --install grafana "${CHART_GRAF}" --namespace "${MON_NS}" \
  -f "${WORK}/grafana-values.yaml"
kubectl -n "${MON_NS}" rollout status deployment/grafana --timeout=600s

# Bersihkan dashboard lama yang masih menempel di folder per komponen.
for U in cfk-op-kafka cfk-op-kraftcontroller cfk-op-connect cfk-op-schemaregistry cfk-op-ksqldb cfk-op-controlcenter; do
  curl -s -o /dev/null -u "${GRAFANA_ADMIN_USER}:${GRAFANA_ADMIN_PASS}" \
    -X DELETE "${GRAF}/api/dashboards/uid/${U}" || true
done
# Hapus dashboard lama yang masih memakai tag versi lampau atau tanpa tag.
for U in $(curl -s -u "${GRAFANA_ADMIN_USER}:${GRAFANA_ADMIN_PASS}" "${GRAF}/api/search?query=&type=dash-db" \
  | jq -r '.[] | select((.tags|length)==0 or (.tags|index("6.0.x"))) | .uid'); do
  curl -s -o /dev/null -u "${GRAFANA_ADMIN_USER}:${GRAFANA_ADMIN_PASS}" \
    -X DELETE "${GRAF}/api/dashboards/uid/${U}" || true
done
for F in "Confluent (upstream)" kafka kraftcontroller connect schemaregistry ksqldb controlcenter; do
  FUID=$(curl -s -u "${GRAFANA_ADMIN_USER}:${GRAFANA_ADMIN_PASS}" "${GRAF}/api/folders?limit=100" \
    | jq -r --arg t "${F}" '.[] | select(.title==$t) | .uid' | head -n 1)
  [ -n "${FUID}" ] && curl -s -o /dev/null -u "${GRAFANA_ADMIN_USER}:${GRAFANA_ADMIN_PASS}" \
    -X DELETE "${GRAF}/api/folders/${FUID}?forceDelete=true" || true
done
# Muat ulang provisioning setelah pembersihan.
kubectl -n "${MON_NS}" rollout restart deployment/grafana >/dev/null
kubectl -n "${MON_NS}" rollout status deployment/grafana --timeout=600s

envsubst '${DOMAIN} ${MONITORING_NAMESPACE}' < "${PROJECT_DIR}/crds/grafana-route.yaml.template" | kubectl apply -f -

curl -sf --max-time 30 "${PROM}/-/ready" >/dev/null || { echo "GAGAL: Prometheus belum ready"; exit 1; }
UP=0
for I in $(seq 1 18); do
  UP=$(curl -s --max-time 30 "${PROM}/api/v1/targets?state=active" \
    | jq '[.data.activeTargets[] | select(.health=="up")] | length')
  [ "${UP:-0}" -ge 26 ] && break
  sleep 10
done
[ "${UP:-0}" -ge 26 ] || { echo "GAGAL: target scrape up ${UP:-0}, butuh minimal 26 (13 pod + 12 node/cAdvisor + Prometheus)"; exit 1; }
echo "Prometheus target up: ${UP}"

curl -sf --max-time 30 "${GRAF}/api/health" >/dev/null || { echo "GAGAL: Grafana belum ready"; exit 1; }
DS=$(curl -s --max-time 30 -u "${GRAFANA_ADMIN_USER}:${GRAFANA_ADMIN_PASS}" "${GRAF}/api/datasources" \
  | jq '[.[] | select(.name=="Prometheus")] | length')
[ "${DS:-0}" -ge 1 ] || { echo "GAGAL: datasource Prometheus tidak ada"; exit 1; }
DASH=$(curl -s --max-time 30 -u "${GRAFANA_ADMIN_USER}:${GRAFANA_ADMIN_PASS}" "${GRAF}/api/search?query=Confluent&type=dash-db" \
  | jq 'length')
[ "${DASH:-0}" -ge 6 ] || { echo "GAGAL: dashboard Confluent ${DASH:-0}, butuh minimal 6"; exit 1; }
echo "Grafana datasource=${DS} dashboard=${DASH}"

# Gate dashboard: layout seragam dan setiap panel statistik berisi data.
dashboard_gate() {
  local F NAME BAD EMPTY TOTAL OK N E
  for F in "${PROJECT_DIR}"/assets/dashboards/confluent-platform-*.json; do
    NAME=$(basename "${F}")
    BAD=$(jq '[.panels[] | select((.type=="stat" and (.gridPos.w!=6 or .gridPos.h!=4)) or (.type=="timeseries" and (.gridPos.w!=12 or .gridPos.h!=8)))] | length' "${F}")
    [ "${BAD}" = "0" ] || { echo "GAGAL: ${NAME} punya ${BAD} panel ukuran tidak seragam"; exit 1; }
    EMPTY=0
    while IFS= read -r E; do
      [ -n "${E}" ] || continue
      N=$(curl -s --max-time 30 --get --data-urlencode "query=${E}" "${PROM}/api/v1/query" \
        | jq -r '.data.result | length' 2>/dev/null)
      if [ "${N:-0}" -lt 1 ]; then
        echo "GAGAL: ${NAME} panel statistik tanpa data: ${E}"
        EMPTY=$((EMPTY + 1))
      fi
    done < <(jq -r '.panels[] | select(.type=="stat") | .targets[]?.expr' "${F}")
    [ "${EMPTY}" -eq 0 ] || exit 1
    TOTAL=0; OK=0
    while IFS= read -r E; do
      [ -n "${E}" ] || continue
      TOTAL=$((TOTAL + 1))
      N=$(curl -s --max-time 30 --get --data-urlencode "query=${E}" "${PROM}/api/v1/query" \
        | jq -r '.data.result | length' 2>/dev/null)
      [ "${N:-0}" -ge 1 ] && OK=$((OK + 1))
    done < <(jq -r '.panels[] | select(.type=="timeseries") | .targets[]?.expr' "${F}")
    [ "${OK}" -ge $((TOTAL / 2)) ] \
      || { echo "GAGAL: ${NAME} hanya ${OK}/${TOTAL} query timeseries berisi data"; exit 1; }
    echo "Dashboard ${NAME}: statistik lengkap, timeseries ${OK}/${TOTAL}"
  done
}
dashboard_gate

# Metadata dashboard: timezone dan tag versi image.
for F in "${PROJECT_DIR}"/assets/dashboards/confluent-platform-*.json; do
  TZ=$(jq -r '.timezone' "${F}")
  TAG=$(jq -r '.tags // [] | index("confluent-platform-8.3.2")' "${F}")
  [ "${TZ}" = "Asia/Jakarta" ] || { echo "GAGAL: ${F##*/} timezone=${TZ}"; exit 1; }
  [ "${TAG}" != "null" ] || { echo "GAGAL: ${F##*/} tanpa tag confluent-platform-8.3.2"; exit 1; }
done
echo "Metadata dashboard: timezone dan tag OK"

prom_value() {
  curl -s --max-time 30 --get --data-urlencode "query=$1" "${PROM}/api/v1/query" \
    | jq -r '.data.result[0].value[1] // "NaN"'
}
URP=$(prom_value 'sum(kafka_server_replicamanager_value{name="UnderReplicatedPartitions"})')
[ "${URP}" = "0" ] || { echo "GAGAL: URP=${URP}, seharusnya 0"; exit 1; }
AC=$(prom_value 'max(kafka_controller_kafkacontroller_value{name="ActiveBrokerCount"})')
LAG=$(prom_value 'max(kafka_controller_kafkacontroller_value{name="LastAppliedRecordLagMs"})')
[ "${AC}" != "NaN" ] && [ "${AC}" -gt 0 ] || { echo "GAGAL: ActiveBrokerCount=${AC}"; exit 1; }
[ "${LAG}" != "NaN" ] || { echo "GAGAL: LastAppliedRecordLagMs tidak ada"; exit 1; }
PART_MAX=$(prom_value 'max(kafka_controller_kafkacontroller_value{name="GlobalPartitionCount"})')
[ "${PART_MAX}" != "NaN" ] && [ "${PART_MAX}" -gt 0 ] \
  || { echo "GAGAL: GlobalPartitionCount=${PART_MAX}"; exit 1; }
echo "Nilai panel: URP=${URP} ActiveBroker=${AC} LagMs=${LAG} Partitions=${PART_MAX}"

Q=$(curl -s --max-time 30 --get --data-urlencode 'query=count(kafka_server_replicamanager_value{name="LeaderCount"})' \
  "${PROM}/api/v1/query" | jq -r '.data.result | length')
[ "${Q:-0}" -ge 1 ] || { echo "GAGAL: query LeaderCount tidak mengembalikan data"; exit 1; }
echo "Monitoring siap: target=${UP} datasource=${DS} dashboard=${DASH}"
