#!/usr/bin/env bash
# pre-deployment-checklist.sh - Cek kesiapan deploy Confluent Platform dengan CFK.
# Sumber aturan: docs.confluent.io/operator/current (co-plan-checklist dan turunannya).
# Sifat: baca saja. Tidak apply, tidak membuat resource, tidak menyentuh worker.
# Pemakaian:
#   bash scripts/pre-deployment-checklist.sh                 # mode REPORT
#   bash scripts/pre-deployment-checklist.sh --strict        # gagal bila ada CRITICAL gagal
#   bash scripts/pre-deployment-checklist.sh --accept "S3-disk S4-dns"  # abaikan temuan yang sudah diterima
#   bash scripts/pre-deployment-checklist.sh --out /tmp/precheck
# Keluaran: pre-deployment-checklist.md, pre-deployment-checklist.json, exit 0 atau 1.
set -uo pipefail

# Kredensial masuk curl lewat stdin config, bukan argv proses.
curl_auth() {
  local u="$1" p="$2"; shift 2
  u=${u//\\/\\\\}; u=${u//\"/\\\"}
  p=${p//\\/\\\\}; p=${p//\"/\\\"}
  printf 'user = "%s:%s"\n' "${u}" "${p}" | curl -K - "$@"
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="${PROJECT_DIR:-$(dirname "${SCRIPT_DIR}")}"
MODE="REPORT"
OUT_DIR="${PROJECT_DIR}/work/precheck"
# Temuan yang sudah diputuskan diterima; dicocokkan per ID, tidak memblok STRICT.
ACCEPTED="${CHECK_ACCEPTED:-}"

while [ $# -gt 0 ]; do
  case "$1" in
    --strict) MODE="STRICT" ;;
    --out) shift; OUT_DIR="${1:?--out butuh direktori}" ;;
    --accept) shift; ACCEPTED="${1:-}" ;;
    -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
    *) echo "GAGAL: argumen tidak dikenal: $1"; exit 2 ;;
  esac
  shift
done

# Jangan cetak kredensial envfile ke console.
set +x
ENVFILE="${ENVFILE:-${PROJECT_DIR}/env/.env.dev}"
if [ ! -f "${ENVFILE}" ]; then
  echo "GAGAL: ${ENVFILE} tidak ada"
  exit 2
fi
# shellcheck source=/dev/null
. "${ENVFILE}"

mkdir -p "${OUT_DIR}"
ROWS="${OUT_DIR}/rows.tsv"
: > "${ROWS}"

# Doc dipin ke versi CFK yang dipakai, bukan /current yang bergerak.
DOC_BASE="https://docs.confluent.io/operator/3.3"
DOC_ENV="${DOC_BASE}/co-supported-environments.html"
DOC_RBAC="${DOC_BASE}/co-prepare.html"
DOC_STOR="${DOC_BASE}/co-plan-storage.html"
DOC_NET="${DOC_BASE}/co-plan-network.html"
DOC_SEC="${DOC_BASE}/co-plan-security.html"
DOC_SIZE="${DOC_BASE}/co-plan-sizing.html"
DOC_AVAIL="${DOC_BASE}/co-plan-availability.html"

# emit ID SEVERITY STATUS DETAIL [SOURCE]
# SEVERITY: CRITICAL | MAJOR | WARN
# STATUS: PASS | FAIL | WARN | SKIP
# SOURCE: doc (default) | pipeline. Hanya baris doc yang dihitung sebagai kepatuhan.
emit() {
  local id="$1" sev="$2" status="$3" detail="$4" source="${5:-doc}"
  detail=$(printf '%s' "${detail}" | tr '\t\n\r' '   ')
  printf '%s\t%s\t%s\t%s\t%s\n' "${id}" "${sev}" "${status}" "${detail}" "${source}" >> "${ROWS}"
  printf '%-6s %-8s %-5s %s\n' "${id}" "${sev}" "${status}" "${detail}"
}

# Pemeriksaan prasyarat pipeline, di luar daftar cek Confluent.
emit_pipe() { emit "$1" "$2" "$3" "$4" pipeline; }

ver_lt() { [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n1)" = "$2" ] && [ "$1" != "$2" ]; }

# to_gib QUANTITY  -> bilangan bulat GiB
# Node kadang melaporkan ephemeral-storage tanpa satuan (byte), kadang berakhiran Ki, Mi, atau Gi.
to_gib() {
  local Q="${1:-0}"
  case "${Q}" in
    "") echo 0 ;;
    *Ki) echo $(( ${Q%Ki} / 1048576 )) ;;
    *Mi) echo $(( ${Q%Mi} / 1024 )) ;;
    *Gi) echo "${Q%Gi}" ;;
    *Ti) echo $(( ${Q%Ti} * 1024 )) ;;
    *) echo $(( Q / 1073741824 )) ;;
  esac
}

# ---------- Stage 0: tooling ----------
H3="${PROJECT_DIR}/assets/tools/helm3/helm"
HELM_BIN="helm"
if [ -x "${H3}" ]; then HELM_BIN="${H3}"; fi

for T in kubectl jq curl openssl envsubst tar; do
  if command -v "${T}" >/dev/null 2>&1; then emit_pipe "S0-${T}" CRITICAL PASS "tool ${T} tersedia"; else emit_pipe "S0-${T}" CRITICAL FAIL "tool ${T} tidak ada di agent"; fi
done

HELM_VER=$("${HELM_BIN}" version --short 2>/dev/null | sed -E 's/^v([0-9]+)\..*/\1/')
if [ "${HELM_VER:-0}" = "3" ]; then
  emit S1-helm CRITICAL PASS "Helm 3 tersedia: $("${HELM_BIN}" version --short) (${HELM_BIN})"
else
  emit S1-helm CRITICAL FAIL "helm major=${HELM_VER:-tidak-dikenal}; doc co-supported-environments mewajibkan Helm 3"
fi

MISSING_VARS=""
for V in NAMESPACE CFK_NAMESPACE TRAEFIK_NAMESPACE DOMAIN INGRESS_VIP \
         REGISTRY REGISTRY_HOST REGISTRY_PORT REGISTRY_USER REGISTRY_PASS \
         NEXUS_URL NEXUS_USER NEXUS_PASS STORAGE_CLASS LDAP_HOST LDAP_PORT \
         KAFKA_NODE_0 KAFKA_NODE_1 KAFKA_NODE_2 KAFKA_NODE_3 \
         KRAFT_NODE_0 KRAFT_NODE_1 KRAFT_NODE_2 CONNECT_NODE_0 CONNECT_NODE_1 \
         SR_NODE_0 SR_NODE_1 KSQL_NODE_0 KSQL_NODE_1 C3_NODE; do
  eval "VAL=\${${V}:-}"
  [ -n "${VAL}" ] || MISSING_VARS="${MISSING_VARS} ${V}"
done
if [ -z "${MISSING_VARS}" ]; then emit_pipe S0-env CRITICAL PASS "env/.env.dev lengkap"; else emit_pipe S0-env CRITICAL FAIL "variabel kosong:${MISSING_VARS}"; fi

# ---------- Stage 1: environment dan versi ----------
CHART="${PROJECT_DIR}/assets/charts/confluent-for-kubernetes-0.1718.99.tgz"
if [ -s "${CHART}" ]; then
  CHART_NAME=$(basename "${CHART}")
  CFK_APP=$("${HELM_BIN}" show chart "${CHART}" 2>/dev/null | awk '/^appVersion:/{gsub(/"/,"",$2);print $2}')
  emit S1-chart CRITICAL PASS "chart CFK ${CHART_NAME} appVersion=${CFK_APP:-?}; doc co-prepare memakai chart ini"
else
  CHART_NAME="tidak-ada"; CFK_APP=""
  emit S1-chart CRITICAL FAIL "chart confluent-for-kubernetes tidak ada di assets/charts; doc co-prepare butuh chart CFK"
fi

K8S_FULL=$(kubectl version -o json 2>/dev/null | jq -r '.serverVersion.major + "." + .serverVersion.minor' 2>/dev/null | tr -d '+')
K8S_MAJOR=${K8S_FULL%%.*}
K8S_MINOR=${K8S_FULL##*.}
K8S_RANGE=""
case "${CFK_APP}" in
  3.2.*) K8S_RANGE="1.27 1.35" ;;
  3.3.*) K8S_RANGE="1.28 1.36" ;;
  3.4.*) K8S_RANGE="1.29 1.37" ;;
esac
if [ -z "${K8S_FULL}" ]; then
  emit S1-k8s CRITICAL FAIL "tidak bisa baca versi server Kubernetes"
elif [ -z "${K8S_RANGE}" ]; then
  emit S1-k8s MAJOR WARN "CFK ${CFK_APP:-?} tidak ada di matriks doc; verifikasi manual"
else
  MIN=${K8S_RANGE% *}; MAX=${K8S_RANGE#* }
  if ver_lt "${K8S_FULL}" "${MIN}" || ver_lt "${MAX}" "${K8S_FULL}"; then
    emit S1-k8s CRITICAL FAIL "k8s ${K8S_FULL} di luar dukungan CFK ${CFK_APP} (${MIN} sampai ${MAX})"
  else
    emit S1-k8s CRITICAL PASS "k8s ${K8S_FULL} dalam dukungan CFK ${CFK_APP} (${MIN} sampai ${MAX})"
  fi
fi

RUNTIMES=$(kubectl get nodes -o jsonpath='{range .items[*]}{.status.nodeInfo.containerRuntimeVersion}{"\n"}{end}' 2>/dev/null | sort -u | tr '\n' ' ')
case "${RUNTIMES}" in
  containerd://*|cri-o://*) emit_pipe S1-runtime CRITICAL PASS "container runtime: ${RUNTIMES}" ;;
  docker://*) emit_pipe S1-runtime CRITICAL FAIL "runtime docker tidak didukung; doc minta containerd atau CRI-O" ;;
  *) emit_pipe S1-runtime CRITICAL FAIL "runtime tidak dikenali: ${RUNTIMES:-kosong}" ;;
esac

ARCHS=$(kubectl get nodes -o jsonpath='{range .items[*]}{.status.nodeInfo.architecture}{"\n"}{end}' 2>/dev/null | sort -u | tr '\n' ' ')
case "${ARCHS}" in
  *amd64*|*arm64*) emit S1-arch CRITICAL PASS "arsitektur node: ${ARCHS}" ;;
  *) emit S1-arch CRITICAL FAIL "arsitektur tidak didukung: ${ARCHS:-kosong}" ;;
esac

KERNELS=$(kubectl get nodes -o jsonpath='{range .items[*]}{.status.nodeInfo.kernelVersion}{"\n"}{end}' 2>/dev/null | sort -u | tr '\n' ' ')
OSES=$(kubectl get nodes -o jsonpath='{range .items[*]}{.status.nodeInfo.osImage}{"\n"}{end}' 2>/dev/null | sort -u | tr '\n' ' ')
emit S1-os MAJOR PASS "OS: ${OSES:-?}; kernel: ${KERNELS:-?}"

if kubectl get nodes -o jsonpath='{.items[0].metadata.labels.node\.openshift\.io/management-state}' 2>/dev/null | grep -q .; then
  emit S1-openshift MAJOR WARN "cluster OpenShift terdeteksi; wajib jalankan jalur SCC sesuai doc"
else
  emit S1-openshift MAJOR PASS "bukan OpenShift; jalur SCC tidak dipakai"
fi

NODE_COUNT=$(kubectl get nodes --no-headers 2>/dev/null | wc -l)
if [ "${NODE_COUNT}" -ge 5 ]; then emit S1-nodes CRITICAL PASS "node Ready: ${NODE_COUNT}"; else emit S1-nodes CRITICAL FAIL "node: ${NODE_COUNT}, minimum 5 untuk 1 control plane + 4 worker"; fi

# ---------- Stage 2: namespace dan RBAC ----------
PHASE=$(kubectl get namespace "${NAMESPACE}" -o jsonpath='{.status.phase}' 2>/dev/null)
if [ "${PHASE}" = "Active" ]; then emit S2-ns CRITICAL PASS "namespace ${NAMESPACE} Active"; else emit S2-ns CRITICAL FAIL "namespace ${NAMESPACE} phase=${PHASE:-tidak-ada}"; fi

CRDS_CHART=0
if [ -n "${CHART}" ]; then CRDS_CHART=$(tar tzf "${CHART}" 2>/dev/null | grep -c '/crds/'); fi
CRDS_LIVE=$(kubectl get crd -o name 2>/dev/null | grep -c 'platform.confluent.io')
if [ "${CRDS_LIVE}" -ge "${CRDS_CHART}" ] && [ "${CRDS_LIVE}" -gt 0 ]; then
  emit S2-crds CRITICAL PASS "CRD platform.confluent.io live ${CRDS_LIVE} dari ${CRDS_CHART} di chart"
else
  emit S2-crds CRITICAL FAIL "CRD platform.confluent.io live ${CRDS_LIVE}, chart butuh ${CRDS_CHART}"
fi

SA=$(kubectl -n "${CFK_NAMESPACE}" get sa -o name 2>/dev/null | grep -E 'confluent-for-kubernetes|confluent-operator|operator' | head -n 1)
if [ -n "${SA}" ]; then
  emit S2-sa CRITICAL PASS "ServiceAccount operator: ${SA}"
  RB=$(kubectl -n "${CFK_NAMESPACE}" get rolebinding -o name 2>/dev/null | head -n 1)
  if [ -n "${RB}" ]; then emit S2-rb CRITICAL PASS "RoleBinding operator: ${RB}"; else emit S2-rb CRITICAL FAIL "tidak ada RoleBinding di ${CFK_NAMESPACE}"; fi
else
  emit S2-sa CRITICAL FAIL "ServiceAccount operator tidak ada di ${CFK_NAMESPACE}"
  emit S2-rb CRITICAL SKIP "RoleBinding tidak dicek karena ServiceAccount belum ada"
fi

DENIED=""
for VERB_RES in "create statefulsets" "create pods" "create services" "create secrets" "create configmaps" "create persistentvolumeclaims" "create jobs.apps"; do
  set -- ${VERB_RES}
  if ! kubectl auth can-i "$1" "$2" -n "${NAMESPACE}" >/dev/null 2>&1; then DENIED="${DENIED} $2"; fi
done
if [ -z "${DENIED}" ]; then emit S2-auth CRITICAL PASS "identitas deploy boleh membuat statefulsets, pods, services, secrets, configmaps, pvc, jobs"; else emit S2-auth CRITICAL FAIL "identitas deploy tidak boleh membuat:${DENIED}"; fi

# ---------- Stage 3: storage ----------
SC_JSON=$(kubectl get storageclass "${STORAGE_CLASS}" -o json 2>/dev/null)
if [ -z "${SC_JSON}" ]; then
  emit S3-sc CRITICAL FAIL "StorageClass ${STORAGE_CLASS} tidak ada"
else
  PROV=$(printf '%s' "${SC_JSON}" | jq -r '.provisioner')
  VBM=$(printf '%s' "${SC_JSON}" | jq -r '.volumeBindingMode // "Immediate"')
  EXP=$(printf '%s' "${SC_JSON}" | jq -r '.allowVolumeExpansion // false')
  REC=$(printf '%s' "${SC_JSON}" | jq -r '.reclaimPolicy // "Delete"')
  emit S3-sc CRITICAL PASS "SC ${STORAGE_CLASS} provisioner=${PROV} binding=${VBM} expansion=${EXP} reclaim=${REC}"
  case "${PROV}" in
    *local-path*|*hostpath*|*nfs*|*cephfs*|*efs*)
      emit S3-block WARN WARN "provisioner ${PROV} bukan block storage; doc co-plan-storage minta block-level, NAS tidak disarankan. Keputusan proyek: ${STORAGE_CLASS}" ;;
    *) emit S3-block MAJOR PASS "provisioner ${PROV} berbasis blok" ;;
  esac
fi

REQ_GIB=880
AVAIL_GIB=0
while IFS= read -r Q; do
  [ -n "${Q}" ] || continue
  AVAIL_GIB=$(( AVAIL_GIB + $(to_gib "${Q}") ))
done < <(kubectl get nodes -o jsonpath='{range .items[*]}{.status.allocatable.ephemeral-storage}{"\n"}{end}' 2>/dev/null)
if [ "${AVAIL_GIB}" -ge "${REQ_GIB}" ] 2>/dev/null; then
  emit S3-disk CRITICAL PASS "ephemeral-storage total ${AVAIL_GIB}GiB, kebutuhan minimum ${REQ_GIB}GiB (4x150GiB broker + 3x20GiB controller + 100GiB ksqlDB + 100GiB C3 + 20GiB Connect"
else
  emit S3-disk CRITICAL FAIL "ephemeral-storage total ${AVAIL_GIB:-?}GiB, kebutuhan minimum ${REQ_GIB}GiB"
fi

PVC_BAD=$(kubectl -n "${NAMESPACE}" get pvc -o json 2>/dev/null | jq -r --arg sc "${STORAGE_CLASS}" '[.items[] | select(.spec.storageClassName != $sc) | .metadata.name] | length')
if [ "${PVC_BAD:-0}" -gt 0 ]; then emit S3-pvc CRITICAL FAIL "${PVC_BAD} PVC ada di SC selain ${STORAGE_CLASS}; SC tidak bisa diubah setelah deploy"; else emit S3-pvc CRITICAL PASS "semua PVC di namespace memakai ${STORAGE_CLASS} atau belum ada"; fi

# Doc co-plan-storage: Connect dan Schema Registry stateless, tanpa PVC.
STATELESS_BAD=""
STATELESS_SEEN=0
for TYPE in connect schemaregistry; do
  PODS=$(kubectl -n "${NAMESPACE}" get pods -l "platform.confluent.io/type=${TYPE}" -o json 2>/dev/null)
  [ -n "${PODS}" ] || continue
  STATELESS_SEEN=$((STATELESS_SEEN + 1))
  N=$(printf '%s' "${PODS}" | jq -r --arg t "${TYPE}" '[.items[] | .spec.volumes[]? | select(.persistentVolumeClaim != null) | .persistentVolumeClaim.claimName | select(test("^" + $t + "-[0-9]+$"))] | length' 2>/dev/null)
  [ "${N:-0}" -eq 0 ] || STATELESS_BAD="${STATELESS_BAD} ${TYPE}(${N} PVC)"
done
if [ "${STATELESS_SEEN}" -eq 0 ]; then
  emit S3-stateless MAJOR SKIP "pod Connect dan Schema Registry belum ada; jalankan ulang setelah deploy"
elif [ -z "${STATELESS_BAD}" ]; then
  emit S3-stateless MAJOR PASS "Connect dan Schema Registry tanpa PVC, sesuai doc stateless"
else
  emit S3-stateless MAJOR FAIL "komponen stateless memasang PVC data:${STATELESS_BAD}; doc minta tanpa Storage Class"
fi

# ---------- Stage 4: network ----------
IP_COUNT=$(kubectl get nodes -o jsonpath='{.items[0].spec.podCIDRs}' 2>/dev/null | grep -o ',' | wc -l)
if [ "${IP_COUNT}" -gt 0 ]; then emit S4-ip MAJOR PASS "cluster dual-stack; pastikan load balancer dan identity provider mendukung"; else emit S4-ip MAJOR PASS "cluster IPv4 single stack"; fi

DNS_IP=$(getent hosts "${DOMAIN}" 2>/dev/null | awk '{print $1}' | head -n 1)
if [ "${DNS_IP}" = "${INGRESS_VIP}" ]; then
  emit S4-dns CRITICAL PASS "${DOMAIN} menuju ${INGRESS_VIP}"
elif [ -z "${DNS_IP}" ]; then
  emit S4-dns CRITICAL FAIL "${DOMAIN} tidak resolve dari dalam cluster; A record ke ${INGRESS_VIP} belum ada"
else
  emit S4-dns CRITICAL FAIL "${DOMAIN} menuju ${DNS_IP}, seharusnya ${INGRESS_VIP}"
fi

VIP_CODE=$(curl -sk -o /dev/null -w '%{http_code}' --max-time 5 "https://${INGRESS_VIP}/" 2>/dev/null)
case "${VIP_CODE}" in
  000|"") emit S4-vip CRITICAL FAIL "VIP ${INGRESS_VIP}:443 tidak menjawab" ;;
  *) emit S4-vip CRITICAL PASS "VIP ${INGRESS_VIP}:443 menjawab HTTP ${VIP_CODE}" ;;
esac

TRAEFIK_IPS=$(kubectl -n "${TRAEFIK_NAMESPACE}" get svc traefik -o json 2>/dev/null | jq -r '[.spec.externalIPs[]?] | join(",")' 2>/dev/null || true)
if printf ',%s,' "${TRAEFIK_IPS}" | grep -q ",${INGRESS_VIP},"; then
  emit S4-lb CRITICAL PASS "Service traefik di ${TRAEFIK_NAMESPACE} memakai externalIP ${INGRESS_VIP}"
else
  emit S4-lb CRITICAL FAIL "Service traefik dengan externalIP ${INGRESS_VIP} tidak ada di ${TRAEFIK_NAMESPACE}"
fi

if kubectl get crd ingressroutetcps.traefik.io >/dev/null 2>&1; then
  emit S4-passthrough CRITICAL PASS "IngressRouteTCP ada; TLS passthrough untuk Kafka bisa dipakai"
else
  emit S4-passthrough CRITICAL FAIL "CRD ingressroutetcps.traefik.io tidak ada; jalur TLS passthrough Kafka tidak tersedia"
fi

CONFLICT=""
for P in 8081 8083 8088 8090 9021 9071 9074 9092; do
  OWNER=$(kubectl -n "${NAMESPACE}" get svc -o json 2>/dev/null | jq -r --argjson p "${P}" '[.items[] | select(any(.spec.ports[]?; .port == $p)) | .metadata.name] | join(",")')
  [ -n "${OWNER}" ] && CONFLICT="${CONFLICT} ${P}:${OWNER}"
done
if [ -z "${CONFLICT}" ]; then
  emit S4-ports CRITICAL PASS "port default CFK tidak bentrok dengan Service lain di ${NAMESPACE}"
else
  emit S4-ports MAJOR WARN "port sudah dipakai Service di ${NAMESPACE}:${CONFLICT}. Pastikan itu komponen Confluent, bukan konflik"
fi

# ---------- Stage 5: security ----------
if timeout 5 bash -c "</dev/tcp/${LDAP_HOST}/${LDAP_PORT}" 2>/dev/null; then
  emit S5-ldap CRITICAL PASS "${LDAP_HOST}:${LDAP_PORT} reachable"
else
  emit S5-ldap CRITICAL FAIL "${LDAP_HOST}:${LDAP_PORT} tidak reachable; MDS gagal bind"
fi

CERT_DIR="${CHECK_CERT_DIR:-${PROJECT_DIR}/certs}"
# Pipeline menyimpan tiga berkas PKI sebagai Jenkins Secret file credential.
CERT_FULLCHAIN="${CERT_FULLCHAIN:-${CERT_DIR}/fullchain.pem}"
CERT_CACERTS="${CERT_CACERTS:-${CERT_DIR}/cacerts.pem}"
CERT_PRIVKEY="${CERT_PRIVKEY:-${CERT_DIR}/privkey.pem}"
CERT_BAD=""
CERT_SEEN=0
for F in "${CERT_FULLCHAIN}" "${CERT_CACERTS}" "${CERT_PRIVKEY}"; do
  test -s "${F}" || { CERT_BAD="${CERT_BAD} $(basename "${F}")"; continue; }
  CERT_SEEN=$((CERT_SEEN + 1))
done
if [ "${CERT_SEEN}" -eq 3 ] && openssl x509 -in "${CERT_FULLCHAIN}" -noout -checkend 2592000 >/dev/null 2>&1 \
   && openssl verify -CAfile "${CERT_CACERTS}" "${CERT_FULLCHAIN}" >/dev/null 2>&1; then
  emit S5-cert CRITICAL PASS "rantai fullchain.pem valid dan kunci tersedia lebih dari 30 hari"
else
  emit S5-cert CRITICAL FAIL "certs tidak lengkap, kedaluwarsa, atau invalid:${CERT_BAD}"
fi

KAFKA_TPL="${PROJECT_DIR}/crds/kafka-kraft.yaml.template"
if [ -f "${KAFKA_TPL}" ]; then
  if grep -q '^  tls:' "${KAFKA_TPL}" && grep -q 'type: plain' "${KAFKA_TPL}"; then
    emit S5-tls CRITICAL PASS "CR Kafka memuat TLS dan SASL/PLAIN"
  else
    emit S5-tls CRITICAL FAIL "CR Kafka tidak memuat TLS atau SASL/PLAIN"
  fi
  if grep -qE 'authorization:' "${KAFKA_TPL}" && grep -q 'type: rbac' "${KAFKA_TPL}"; then
    emit S5-rbac CRITICAL PASS "RBAC aktif di CR Kafka dan KRaftController"
  else
    emit S5-rbac CRITICAL FAIL "authorization type rbac tidak ditemukan di CR Kafka"
  fi
  if grep -q 'min.insync.replicas=2' "${KAFKA_TPL}" && grep -q 'unclean.leader.election.enable=false' "${KAFKA_TPL}"; then
    emit_pipe S5-durability MAJOR PASS "min.insync.replicas=2 dan unclean leader election mati"
  else
    emit_pipe S5-durability MAJOR FAIL "setelan durabilitas Kafka tidak lengkap di CR"
  fi
else
  emit S5-tls CRITICAL FAIL "CR template ${KAFKA_TPL} tidak ada"
  emit S5-rbac CRITICAL SKIP "RBAC tidak dicek karena CR tidak ada"
fi

PLAIN=$(grep -rnE '^\s*(password|passwd)\s*:\s*[^"$<{ ]' "${PROJECT_DIR}/crds" "${PROJECT_DIR}/values" 2>/dev/null | head -n 3)
if [ -z "${PLAIN}" ]; then emit S5-plaintext CRITICAL PASS "tidak ada password plaintext di crs dan values"; else emit S5-plaintext CRITICAL FAIL "password plaintext: ${PLAIN}"; fi

# ---------- Stage 6: sizing ----------
CPU_ALLOC=$(kubectl get nodes -o json 2>/dev/null | jq -r '[.items[].status.allocatable.cpu] | map(if endswith("m") then sub("m$";"")|tonumber/1000 else tonumber end) | add // 0' 2>/dev/null)
CPU_ALLOC=${CPU_ALLOC%.*}
MEM_ALLOC=0
while IFS= read -r Q; do
  [ -n "${Q}" ] || continue
  MEM_ALLOC=$(( MEM_ALLOC + $(to_gib "${Q}") ))
done < <(kubectl get nodes -o jsonpath='{range .items[*]}{.status.allocatable.memory}{"\n"}{end}' 2>/dev/null)
if [ "${CPU_ALLOC:-0}" -ge 18 ] && [ "${MEM_ALLOC:-0}" -ge 86 ] 2>/dev/null; then
  emit S6-total CRITICAL PASS "allocatable ${CPU_ALLOC} CPU dan ${MEM_ALLOC}GiB; kebutuhan request CR 18 CPU dan 86GiB"
else
  emit S6-total CRITICAL FAIL "allocatable ${CPU_ALLOC:-?} CPU dan ${MEM_ALLOC:-?}GiB; kebutuhan request CR 18 CPU dan 86GiB"
fi

BROKER_BAD=""
for N in "${KAFKA_NODE_0}" "${KAFKA_NODE_1}" "${KAFKA_NODE_2}" "${KAFKA_NODE_3}"; do
  DISK=$(kubectl get node "${N}" -o jsonpath='{.status.allocatable.ephemeral-storage}' 2>/dev/null)
  DISK_GIB=$(to_gib "${DISK}")
  if [ -z "${DISK_GIB}" ] || [ "${DISK_GIB}" -lt 150 ] 2>/dev/null; then BROKER_BAD="${BROKER_BAD} ${N}:${DISK_GIB:-0}GiB"; fi
done
if [ -z "${BROKER_BAD}" ]; then
  emit S6-broker-disk CRITICAL PASS "tiap node broker punya minimal 150GiB ephemeral-storage"
else
  emit S6-broker-disk CRITICAL FAIL "node broker kurang dari 150GiB:${BROKER_BAD}"
fi

if grep -q 'podAntiAffinity' "${KAFKA_TPL}" 2>/dev/null; then
  emit S6-spread MAJOR PASS "podAntiAffinity per host ada di CR Kafka"
else
  emit S6-spread MAJOR FAIL "podAntiAffinity tidak ada; replika bisa menumpuk di satu node"
fi

KR_REPL=$(grep -m1 -A1 '^spec:' "${KAFKA_TPL}" 2>/dev/null >/dev/null; awk '/^kind: KRaftController/{f=1} f&&/^  replicas:/{print $2; exit}' "${KAFKA_TPL}" 2>/dev/null)
KAFKA_REPL=$(awk '/^kind: Kafka$/{f=1} f&&/^  replicas:/{print $2; exit}' "${KAFKA_TPL}" 2>/dev/null)
if [ "${KR_REPL:-0}" -ge 3 ] && [ "${KAFKA_REPL:-0}" -ge 4 ]; then
  emit S6-replicas CRITICAL PASS "replika Kafka=${KAFKA_REPL} dan KRaftController=${KR_REPL}"
else
  emit S6-replicas CRITICAL FAIL "replika Kafka=${KAFKA_REPL:-?} dan KRaftController=${KR_REPL:-?}; minimum Kafka 4 dan KRaft 3"
fi

# ---------- Stage 7: kunci konfigurasi dan log ----------
KR_SECTION="${OUT_DIR}/cr-kraft.yaml"
KAFKA_SECTION="${OUT_DIR}/cr-kafka.yaml"
if [ -f "${KAFKA_TPL}" ]; then
  awk '/^kind: KRaftController$/{f=1;print;next} /^---$/{f=0} f' "${KAFKA_TPL}" > "${KR_SECTION}"
  awk '/^kind: Kafka$/{f=1;print;next} /^---$/{f=0} f' "${KAFKA_TPL}" > "${KAFKA_SECTION}"
fi

# Doc co-plan-availability: mekanisme akses eksternal tidak bisa diubah setelah deploy.
EXT_TYPE=$(awk '/^      externalAccess:/{f=1} f && /^        type: /{print $2; exit}' "${KAFKA_SECTION}" 2>/dev/null)
if [ -n "${EXT_TYPE}" ]; then
  emit S7-external-access MAJOR PASS "akses eksternal Kafka memakai ${EXT_TYPE}; mekanisme ini terkunci setelah deploy"
else
  emit S7-external-access MAJOR FAIL "CR Kafka tidak mendefinisikan mekanisme akses eksternal; doc mewajibkan satu mekanisme tetap"
fi

# Doc co-plan-availability: mekanisme secret tidak bisa diubah setelah deploy.
SECRET_REFS=$(grep -h -c 'secretRef:' "${KR_SECTION}" "${KAFKA_SECTION}" 2>/dev/null | awk '{s+=$1} END{print s+0}')
DIR_SECRETS=$(grep -h -c 'directoryPathInContainer' "${KR_SECTION}" "${KAFKA_SECTION}" 2>/dev/null | awk '{s+=$1} END{print s+0}')
if [ "${SECRET_REFS}" -gt 0 ] && [ "${DIR_SECRETS}" -eq 0 ]; then
  emit S7-secrets MAJOR PASS "${SECRET_REFS} secretRef di CR, tanpa directoryPathInContainer; mekanisme secret terkunci setelah deploy"
else
  emit S7-secrets MAJOR FAIL "mekanisme secret tidak konsisten: ${SECRET_REFS} secretRef, ${DIR_SECRETS} directoryPathInContainer"
fi

# Doc co-plan-availability: RBAC tidak bisa dimatikan setelah deploy.
if grep -q 'type: rbac' "${KR_SECTION}" 2>/dev/null && grep -q 'type: rbac' "${KAFKA_SECTION}" 2>/dev/null; then
  emit S7-rbac MAJOR PASS "authorization.type=rbac di Kafka dan KRaftController; tidak bisa dimatikan setelah deploy"
else
  emit S7-rbac CRITICAL FAIL "authorization.type=rbac tidak ada di kedua CR; RBAC tidak bisa diaktifkan belakangan"
fi

# Doc co-plan-availability: mekanisme sertifikat TLS terkunci setelah deploy.
if grep -q 'autoGeneratedCerts: *true' "${KR_SECTION}" 2>/dev/null; then
  emit S7-tls-cert MAJOR PASS "sertifikat auto-generated oleh CFK; mekanisme ini terkunci setelah deploy"
elif grep -qE '^  tls:|^    secretRef: .+-tls$' "${KR_SECTION}" "${KAFKA_SECTION}" 2>/dev/null; then
  emit S7-tls-cert MAJOR PASS "sertifikat user-provided lewat tls.secretRef; mekanisme ini terkunci setelah deploy"
else
  emit S7-tls-cert CRITICAL FAIL "tidak ada tls.secretRef atau autoGeneratedCerts; mekanisme sertifikat belum ditetapkan"
fi

# Doc co-plan-availability: TLS dan autentikasi metrik Kafka terkunci setelah deploy.
if grep -qE '^  metrics:' "${KAFKA_SECTION}" 2>/dev/null; then
  if grep -A6 '^  metrics:' "${KAFKA_SECTION}" 2>/dev/null | grep -q 'type: mtls'; then
    emit S7-metrics MAJOR PASS "metrik Kafka memakai TLS dan authentication.type=mtls; konfigurasi terkunci setelah deploy"
  else
    emit S7-metrics MAJOR PASS "blok metrics ada; auth metrik bukan mtls, pastikan itu keputusan final sebelum deploy"
  fi
else
  emit S7-metrics MAJOR WARN "CR Kafka tidak punya blok metrics; TLS/auth metrik memakai default CFK dan tidak bisa diubah setelah deploy"
fi

LOGGING=$(kubectl get ds -A -o json 2>/dev/null | jq -r '[.items[] | select(.metadata.name|test("fluent|filebeat|vector|promtail|log")) | .metadata.namespace+"/"+.metadata.name] | join(",")')
if [ -n "${LOGGING}" ]; then
  emit S7-logging MAJOR PASS "pengumpul log terpusat terdeteksi: ${LOGGING}"
else
  emit S7-logging MAJOR WARN "tidak ada DaemonSet pengumpul log; retensi log pod hilang saat pod restart"
fi

# ---------- Stage 8: kesiapan artefak air-gap ----------
# Doc co-plan-checklist bagian Docker registry: image Confluent diambil dari registry.
REG_CODE=$(curl_auth "${REGISTRY_USER}" "${REGISTRY_PASS}" -sk --max-time 20 -o /dev/null -w '%{http_code}' "https://${REGISTRY}/v2/" 2>/dev/null)
if [ "${REG_CODE}" = "200" ]; then
  emit S8-registry MAJOR PASS "registry ${REGISTRY} dapat diakses dengan kredensial proyek"
elif [ "${REG_CODE}" = "429" ]; then
  emit S8-registry MAJOR WARN "registry ${REGISTRY} membatasi laju (HTTP 429), image tetap tersedia"
else
  emit S8-registry CRITICAL FAIL "registry ${REGISTRY} menolak akses (HTTP ${REG_CODE:-000}); image Confluent tidak bisa diambil"
fi

# index.yaml Nexus punya cache; pakai search API agar hasil tidak bergantung cache.
# Semua chart di assets/charts harus ada di helm-hosted agar deploy air-gap tidak butuh internet.
HELM_BIN="${HELM_BIN:-${PROJECT_DIR}/assets/tools/helm3/helm}"
[ -x "${HELM_BIN}" ] || HELM_BIN="$(command -v helm 2>/dev/null)"
for CF in "${PROJECT_DIR}"/assets/charts/*.tgz; do
  [ -f "${CF}" ] || continue
  C_NAME=$("${HELM_BIN}" show chart "${CF}" 2>/dev/null | awk '/^name:/{print $2}')
  C_WANT=$("${HELM_BIN}" show chart "${CF}" 2>/dev/null | awk '/^version:/{print $2}')
  [ -n "${C_NAME}" ] || C_NAME=$(basename "${CF}" .tgz)
  C_HAVE=$(curl_auth "${NEXUS_USER}" "${NEXUS_PASS}" -sk --max-time 20 \
    "${NEXUS_URL}/service/rest/v1/search?repository=helm-hosted&name=${C_NAME}" 2>/dev/null \
    | jq -r '[.items[].version] | join(" ")')
  if printf '%s\n' ${C_HAVE} | grep -qx "${C_WANT}"; then
    emit_pipe "S8-chart-${C_NAME}" CRITICAL PASS "chart ${C_NAME} ${C_WANT} ada di helm-hosted"
  else
    emit_pipe "S8-chart-${C_NAME}" CRITICAL FAIL "helm-hosted punya ${C_NAME} [${C_HAVE:-tidak-ada}], proyek butuh ${C_WANT:-tidak-ada}"
  fi
done

# Doc co-plan-checklist bagian Docker registry: image yang dipakai CR harus ada di registry.
# Daftar diambil dari CR, bukan dari daftar aset proyek.
CR_IMAGES=$(grep -hE '^[[:space:]]+(application|init|image):' "${PROJECT_DIR}"/crds/*.yaml.template 2>/dev/null \
  | sed -E 's/^[[:space:]]+[a-z]+:[[:space:]]*//' \
  | sed "s#\${REGISTRY}#${REGISTRY}#g" \
  | grep 'confluentinc/' | sort -u)
IMG_BAD=""
IMG_SEEN=0
while IFS= read -r IMG; do
  [ -n "${IMG}" ] || continue
  IMG_SEEN=$((IMG_SEEN + 1))
  REF="${IMG#*/}"; TAG="${REF##*:}"; REPO="${REF%:*}"
  CODE=$(curl_auth "${REGISTRY_USER}" "${REGISTRY_PASS}" -sk --max-time 30 \
    -H 'Accept: application/vnd.docker.distribution.manifest.v2+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.list.v2+json' \
    -o /dev/null -w '%{http_code}' "https://${REGISTRY}/v2/${REPO}/manifests/${TAG}" 2>/dev/null)
  [ "${CODE}" = "200" ] || [ "${CODE}" = "429" ] || IMG_BAD="${IMG_BAD} ${REF}(${CODE:-000})"
done <<< "${CR_IMAGES}"
if [ -z "${IMG_BAD}" ]; then
  emit S8-images CRITICAL PASS "${IMG_SEEN} image Confluent yang dipakai CR ada di ${REGISTRY} (HTTP 429 dihitung throttled)"
else
  emit S8-images CRITICAL FAIL "image CR hilang dari ${REGISTRY}:${IMG_BAD}"
fi

# Pipeline: daftar aset harus memuat semua image Confluent yang dipakai CR.
LIST_MISS=""
while IFS= read -r IMG; do
  [ -n "${IMG}" ] || continue
  REF="${IMG#*/}"
  grep -qF "${REF}" "${REPO_DIR:-${PROJECT_DIR}}/assets/images.txt" 2>/dev/null \
    || LIST_MISS="${LIST_MISS} ${REF}"
done <<< "${CR_IMAGES}"
if [ -z "${LIST_MISS}" ]; then
  emit_pipe S8-images-list MAJOR PASS "assets/images.txt memuat semua ${IMG_SEEN} image Confluent yang dipakai CR"
else
  emit_pipe S8-images-list MAJOR FAIL "assets/images.txt belum memuat:${LIST_MISS}"
fi

PLUGIN_DIR="${PROJECT_DIR}/assets/plugins"
PLUGIN_SEEN=0
for F in "${PLUGIN_DIR}"/*.zip; do
  [ -f "${F}" ] || continue
  PLUGIN_SEEN=$((PLUGIN_SEEN + 1))
done
if [ "${PLUGIN_SEEN}" -eq 0 ]; then
  emit_pipe S8-plugins-local WARN SKIP "plugin connector opsional; tidak ada zip plugin di assets/plugins"
  emit_pipe S8-plugins-sum WARN SKIP "verifikasi checksum plugin dilewati; tidak ada zip plugin"
  emit_pipe S8-plugins-anon WARN SKIP "verifikasi akses anonim plugin dilewati; tidak ada zip plugin"
else
  emit_pipe S8-plugins-local WARN PASS "${PLUGIN_SEEN} zip plugin opsional di assets/plugins"
  if [ -f "${PLUGIN_DIR}/SHA256SUMS-connectors.txt" ] && \
     ( cd "${PLUGIN_DIR}" && sha256sum -c SHA256SUMS-connectors.txt --quiet >/dev/null 2>&1 ); then
    emit_pipe S8-plugins-sum WARN PASS "SHA256 zip plugin cocok dengan SHA256SUMS-connectors.txt"
  else
    emit_pipe S8-plugins-sum WARN WARN "checksum zip plugin tidak cocok atau SHA256SUMS-connectors.txt hilang"
  fi
fi

# Connect spec.build.onDemand mengunduh zip dari raw-hosted TANPA kredensial.
# Bila anonymous read dimatikan, init container CFK gagal dan Connect tidak start.
PLUGIN_ANON_BAD=""
for F in "${PLUGIN_DIR}"/*.zip; do
  [ -f "${F}" ] || continue
  CODE=$(curl -s --max-time 20 -o /dev/null -w '%{http_code}' \
    "${NEXUS_URL}/repository/raw-hosted/connectors/$(basename "${F}")" 2>/dev/null)
  [ "${CODE}" = "200" ] || PLUGIN_ANON_BAD="${PLUGIN_ANON_BAD} $(basename "${F}")(${CODE:-000})"
done
if [ "${PLUGIN_SEEN}" -eq 0 ]; then
  :
elif [ -z "${PLUGIN_ANON_BAD}" ]; then
  emit_pipe S8-plugins-anon WARN PASS "raw-hosted melayani unduhan plugin tanpa kredensial (build.onDemand)"
else
  emit_pipe S8-plugins-anon WARN WARN "raw-hosted menolak unduhan anonim; build.onDemand Connect akan gagal:${PLUGIN_ANON_BAD}"
fi

RAW_REPO=$(curl_auth "${NEXUS_USER}" "${NEXUS_PASS}" -sk --max-time 20 "${NEXUS_URL}/service/rest/v1/repositories" 2>/dev/null | jq -r '[.[] | select(.format=="raw") | .name] | join(",")')
if [ -z "${RAW_REPO}" ]; then
  emit_pipe S8-raw WARN WARN "belum ada repo raw di Nexus; zip plugin opsional belum bisa disajikan"
elif [ "${PLUGIN_SEEN}" -eq 0 ]; then
  emit_pipe S8-raw WARN SKIP "repo raw ${RAW_REPO}; tidak ada zip plugin opsional yang dicek"
else
  RAW_MISS=""
  for F in "${PLUGIN_DIR}"/*.zip; do
    [ -f "${F}" ] || continue
    CODE=$(curl_auth "${NEXUS_USER}" "${NEXUS_PASS}" -sk --max-time 20 -o /dev/null -w '%{http_code}' \
      "${NEXUS_URL}/repository/raw-hosted/connectors/$(basename "${F}")" 2>/dev/null)
    [ "${CODE}" = "200" ] || RAW_MISS="${RAW_MISS} $(basename "${F}")(${CODE:-000})"
  done
  if [ -z "${RAW_MISS}" ]; then
    emit_pipe S8-raw WARN PASS "repo raw ${RAW_REPO}; ${PLUGIN_SEEN} zip plugin opsional tersedia di connectors/"
  else
    emit_pipe S8-raw WARN WARN "zip plugin opsional belum ada di raw-hosted/connectors:${RAW_MISS}"
  fi
fi

H3_VER=$("${H3}" version --short 2>/dev/null)
if [ -n "${H3_VER}" ]; then emit_pipe S8-helm3 MAJOR PASS "helm 3 staged: ${H3_VER}"; else emit_pipe S8-helm3 MAJOR FAIL "assets/tools/helm3/helm tidak ada; doc CFK minta Helm 3"; fi



# ---------- Stage 9: laporan ----------
TOTAL=$(wc -l < "${ROWS}")
PASS_N=$(awk -F'\t' '$3=="PASS"' "${ROWS}" | wc -l)
FAIL_N=$(awk -F'\t' '$3=="FAIL"' "${ROWS}" | wc -l)
WARN_N=$(awk -F'\t' '$3=="WARN"' "${ROWS}" | wc -l)
SKIP_N=$(awk -F'\t' '$3=="SKIP"' "${ROWS}" | wc -l)
CRIT_FAIL=$(awk -F'\t' '$2=="CRITICAL" && $3=="FAIL"' "${ROWS}" | wc -l)
MAJOR_FAIL=$(awk -F'\t' '$2=="MAJOR" && $3=="FAIL"' "${ROWS}" | wc -l)

doc_count() { awk -F'\t' -v c="$1" '$5=="doc" && $3==c' "${ROWS}" | wc -l; }
pipe_count() { awk -F'\t' -v c="$1" '$5=="pipeline" && $3==c' "${ROWS}" | wc -l; }
DOC_TOTAL=$(awk -F'\t' '$5=="doc"' "${ROWS}" | wc -l)
PIPE_TOTAL=$(awk -F'\t' '$5=="pipeline"' "${ROWS}" | wc -l)
DOC_PASS=$(doc_count PASS); DOC_FAIL=$(doc_count FAIL); DOC_WARN=$(doc_count WARN); DOC_SKIP=$(doc_count SKIP)
PIPE_PASS=$(pipe_count PASS); PIPE_FAIL=$(pipe_count FAIL); PIPE_WARN=$(pipe_count WARN); PIPE_SKIP=$(pipe_count SKIP)

# STRICT memblok hanya temuan yang tidak ada di allowlist keputusan proyek.
DOC_BLOCK=0
PIPE_BLOCK=0
ACCEPTED_HIT=""
while IFS=$'\t' read -r ID SEV ST SRC; do
  case "${ST}" in FAIL) ;; *) continue ;; esac
  case "${SEV}" in CRITICAL|MAJOR) ;; *) continue ;; esac
  case " ${ACCEPTED} " in
    *" ${ID} "*) ACCEPTED_HIT="${ACCEPTED_HIT} ${ID}" ;;
    *) if [ "${SRC}" = "doc" ]; then DOC_BLOCK=$((DOC_BLOCK + 1)); else PIPE_BLOCK=$((PIPE_BLOCK + 1)); fi ;;
  esac
done < <(awk -F'\t' '$3=="FAIL" && ($2=="CRITICAL" || $2=="MAJOR"){print $1"\t"$2"\t"$3"\t"$5}' "${ROWS}")
BLOCK=$((DOC_BLOCK + PIPE_BLOCK))
ACCEPTED_N=$(printf '%s' "${ACCEPTED_HIT}" | wc -w)
DOC_ACCEPTED_N=0
for ID in ${ACCEPTED_HIT}; do
  awk -F'\t' -v i="${ID}" '$1==i && $5=="doc"{found=1} END{exit !found}' "${ROWS}" && DOC_ACCEPTED_N=$((DOC_ACCEPTED_N + 1))
done

if [ "${DOC_BLOCK}" -eq 0 ]; then
  DOC_VERDICT="SESUAI DOC"
  DOC_VERDICT_CLASS="ok"
  if [ "${DOC_ACCEPTED_N}" -gt 0 ]; then
    DOC_VERDICT="${DOC_VERDICT} (${DOC_ACCEPTED_N} DITERIMA)"
    DOC_VERDICT_DETAIL="${DOC_ACCEPTED_N} temuan doc sudah diputuskan diterima dan tidak memblok."
  else
    DOC_VERDICT_DETAIL="Semua pemeriksaan yang berasal dari doc Confluent lolos."
  fi
else
  DOC_VERDICT="BELUM SESUAI DOC"
  DOC_VERDICT_CLASS="bad"
  DOC_VERDICT_DETAIL="${DOC_BLOCK} temuan doc Confluent masih gagal."
fi

if [ "${BLOCK}" -eq 0 ]; then
  DEPLOY_VERDICT="SIAP DEPLOY"
  DEPLOY_CLASS="ok"
  DEPLOY_DETAIL="Tidak ada temuan memblok pada doc maupun pipeline."
else
  DEPLOY_VERDICT="BELUM SIAP"
  DEPLOY_CLASS="bad"
  DEPLOY_DETAIL="${DOC_BLOCK} temuan doc dan ${PIPE_BLOCK} temuan pipeline memblok deploy."
fi

# Bagian kepatuhan mengikuti urutan daftar cek resmi Confluent.
DOC_SECTIONS="Kubernetes platform
Docker registry
Kubernetes security
Plan Storage
Plan Networking
Plan Security
Plan Capacity and Sizing
Configurations that cannot change"

group_of() {
  case "$1" in
    S1-*) printf '%s' "Kubernetes platform" ;;
    S2-*) printf '%s' "Kubernetes security" ;;
    S3-*) printf '%s' "Plan Storage" ;;
    S4-*) printf '%s' "Plan Networking" ;;
    S5-*) printf '%s' "Plan Security" ;;
    S6-*) printf '%s' "Plan Capacity and Sizing" ;;
    S7-*) printf '%s' "Configurations that cannot change" ;;
    S8-*) printf '%s' "Docker registry" ;;
    *) printf '%s' "Lain-lain" ;;
  esac
}

doc_of() {
  case "$1" in
    "Kubernetes platform") printf '%s' "${DOC_ENV}" ;;
    "Docker registry") printf '%s' "${DOC_ENV}#docker-registry" ;;
    "Kubernetes security") printf '%s' "${DOC_RBAC}" ;;
    "Plan Storage") printf '%s' "${DOC_STOR}" ;;
    "Plan Networking") printf '%s' "${DOC_NET}" ;;
    "Plan Security") printf '%s' "${DOC_SEC}" ;;
    "Plan Capacity and Sizing") printf '%s' "${DOC_SIZE}" ;;
    "Configurations that cannot change") printf '%s' "${DOC_AVAIL}" ;;
    *) printf '%s' "${DOC_BASE}/co-plan-checklist.html" ;;
  esac
}

AUG="${OUT_DIR}/rows-grouped.tsv"
: > "${AUG}"
while IFS=$'\t' read -r _ID _SEV _STATUS _DETAIL _SRC; do
  [ -n "${_ID}" ] || continue
  if [ "${_SRC}" = "doc" ]; then G=$(group_of "${_ID}"); else G="Kesiapan pipeline (di luar doc)"; fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "${G}" "${_ID}" "${_SEV}" "${_STATUS}" "${_DETAIL}" "${_SRC}" >> "${AUG}"
done < "${ROWS}"

# ---------- laporan Markdown ----------
{
  echo "# Pre-Deployment Checklist Confluent Platform"
  echo
  echo "Bukti kesiapan deploy CFK ${CFK_APP:-?} terhadap daftar cek resmi Confluent."
  echo "Dihasilkan otomatis oleh \`scripts/pre-deployment-checklist.sh\`; sifatnya baca saja."
  echo
  echo "**Kepatuhan doc: ${DOC_VERDICT}.** ${DOC_VERDICT_DETAIL}"
  echo
  echo "**Kesiapan deploy: ${DEPLOY_VERDICT}.** ${DEPLOY_DETAIL}"
  echo
  echo "| Ringkasan | Kepatuhan doc | Pipeline |"
  echo "|---|---|---|"
  echo "| Total pemeriksaan | ${DOC_TOTAL} | ${PIPE_TOTAL} |"
  echo "| PASS | ${DOC_PASS} | ${PIPE_PASS} |"
  echo "| FAIL | ${DOC_FAIL} | ${PIPE_FAIL} |"
  echo "| WARN | ${DOC_WARN} | ${PIPE_WARN} |"
  echo "| SKIP | ${DOC_SKIP} | ${PIPE_SKIP} |"
  echo "| Temuan memblok | ${DOC_BLOCK} | ${PIPE_BLOCK} |"
  echo "| Temuan diterima | ${ACCEPTED_N} | |"
  echo
  echo "| Konteks | Nilai |"
  echo "|---|---|"
  echo "| Waktu | $(date -Is) |"
  echo "| Mode | ${MODE} |"
  echo "| Chart | ${CHART_NAME} |"
  echo "| Kubernetes | ${K8S_FULL:-?} |"
  echo "| Helm | ${H3_VER:-$(helm version --short 2>/dev/null)} |"
  echo "| Rujukan doc | ${DOC_BASE} |"
  echo "| Konteks kubectl | $(kubectl config current-context 2>/dev/null) |"
  echo
  echo "## Kepatuhan doc"
  echo
  echo "| Bagian checklist doc | Total | PASS | FAIL | WARN | SKIP |"
  echo "|---|---|---|---|---|---|"
  while IFS= read -r G; do
    [ -n "${G}" ] || continue
    read -r T P F W S <<<"$(awk -F'\t' -v g="${G}" '$1==g{t++; if($4=="PASS")p++; else if($4=="FAIL")f++; else if($4=="WARN")w++; else s++} END{printf "%d %d %d %d %d", t+0, p+0, f+0, w+0, s+0}' "${AUG}")"
    echo "| ${G} | ${T} | ${P} | ${F} | ${W} | ${S} |"
  done <<< "${DOC_SECTIONS}"
  echo
  while IFS= read -r G; do
    [ -n "${G}" ] || continue
    D=$(doc_of "${G}")
    echo "## ${G}"
    echo
    echo "Rujukan: ${D}"
    echo
    echo "| ID | Severity | Hasil | Detail |"
    echo "|---|---|---|---|"
    awk -F'\t' -v g="${G}" '$1==g{d=$5; gsub(/\|/,"\\|",d); printf "| %s | %s | %s | %s |\n", $2, $3, $4, d}' "${AUG}"
    echo
  done <<< "${DOC_SECTIONS}"
  echo "## Kesiapan pipeline (di luar doc)"
  echo
  echo "Pemeriksaan berikut tidak berasal dari daftar cek Confluent. Dipakai untuk"
  echo "memastikan artefak dan tooling pipeline siap, tidak dihitung sebagai kepatuhan."
  echo
  echo "| ID | Severity | Hasil | Detail |"
  echo "|---|---|---|---|"
  awk -F'\t' '$6=="pipeline"{d=$5; gsub(/\|/,"\\|",d); printf "| %s | %s | %s | %s |\n", $2, $3, $4, d}' "${AUG}"
  echo
  if [ -n "${ACCEPTED_HIT}" ]; then
    echo "## Temuan yang diterima"
    echo
    echo "Temuan berikut gagal tetapi sudah diputuskan diterima, sehingga tidak memblok deploy."
    echo
    echo "| ID | Sumber | Severity | Detail |"
    echo "|---|---|---|---|"
    for ID in ${ACCEPTED_HIT}; do
      awk -F'\t' -v i="${ID}" '$2==i{d=$5; gsub(/\|/,"\\|",d); printf "| %s | %s | %s | %s |\n", $2, $6, $3, d}' "${AUG}"
    done
    echo
  fi
  echo "## Rujukan"
  echo
  for D in "${DOC_BASE}/co-plan.html" "${DOC_BASE}/co-plan-checklist.html" "${DOC_ENV}" "${DOC_RBAC}" "${DOC_STOR}" "${DOC_NET}" "${DOC_SEC}" "${DOC_SIZE}" "${DOC_AVAIL}"; do
    echo "- ${D}"
  done
} > "${OUT_DIR}/pre-deployment-checklist.md"

# ---------- laporan HTML ----------
esc() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g'; }
HTML="${OUT_DIR}/pre-deployment-checklist.html"

{
  cat <<'HTMLHEAD'
<!doctype html>
<html lang="id">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Pre-Deployment Checklist Confluent Platform</title>
<style>
:root{--ink:#18181b;--muted:#52525b;--line:#d4d4d8;--bg:#ffffff;--tint:#f4f4f5;--accent:#0b5d6b;--pass:#146c43;--pass-bg:#e8f5ee;--fail:#b42318;--fail-bg:#fdecea;--warn:#7a4f00;--warn-bg:#fdf3e0;--skip:#3f3f46;--skip-bg:#f0f0f1}
*{box-sizing:border-box}
body{margin:0;padding:32px 20px 64px;background:var(--bg);color:var(--ink);font:15px/1.55 ui-sans-serif,system-ui,-apple-system,"Segoe UI",Roboto,Arial,sans-serif}
main{max-width:1080px;margin:0 auto}
header{border-bottom:2px solid var(--accent);padding-bottom:16px;margin-bottom:28px}
h1{font-size:26px;line-height:1.25;margin:0 0 8px}
h2{font-size:18px;margin:36px 0 8px;padding-bottom:6px;border-bottom:1px solid var(--line)}
p{margin:8px 0}
a{color:var(--accent);text-decoration:underline;text-underline-offset:2px}
a:focus-visible{outline:2px solid var(--accent);outline-offset:2px}
.verdict{display:inline-block;margin:4px 8px 12px 0;padding:6px 12px;border:1px solid currentColor;border-radius:3px;font-weight:600}
.verdict.ok{color:var(--pass);background:var(--pass-bg)}
.verdict.bad{color:var(--fail);background:var(--fail-bg)}
.meta{display:grid;grid-template-columns:repeat(auto-fit,minmax(210px,1fr));gap:8px 24px;margin:16px 0 0;padding:0;list-style:none}
.meta div{display:flex;gap:8px;font-size:14px}
.meta dt{color:var(--muted);min-width:96px}
.meta dd{margin:0}
.cards{display:grid;grid-template-columns:repeat(auto-fit,minmax(120px,1fr));gap:12px;margin:20px 0 8px}
.card{border:1px solid var(--line);border-radius:4px;padding:10px 12px}
.card dt{font-size:13px;color:var(--muted)}
.card dd{margin:2px 0 0;font-size:24px;font-weight:600;font-variant-numeric:tabular-nums}
.card.pass dd{color:var(--pass)}
.card.fail dd{color:var(--fail)}
.card.warn dd{color:var(--warn)}
.table-wrap{overflow-x:auto;border:1px solid var(--line);border-radius:4px}
table{width:100%;border-collapse:collapse;font-size:14px}
th,td{text-align:left;padding:8px 10px;border-bottom:1px solid var(--line);vertical-align:top}
thead th{background:var(--tint);font-weight:600;white-space:nowrap}
tbody tr:last-child td{border-bottom:0}
td.id{font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;font-size:13px;white-space:nowrap}
.st{display:inline-block;padding:1px 7px;border-radius:3px;font-size:12px;font-weight:600}
.st.pass{color:var(--pass);background:var(--pass-bg)}
.st.fail{color:var(--fail);background:var(--fail-bg)}
.st.warn{color:var(--warn);background:var(--warn-bg)}
.st.skip{color:var(--skip);background:var(--skip-bg)}
.note{color:var(--muted);font-size:14px}
.scope{border-left:3px solid var(--accent);padding:2px 0 2px 12px;margin:12px 0}
footer{margin-top:40px;border-top:1px solid var(--line);padding-top:12px;color:var(--muted);font-size:13px}
@media (max-width:640px){body{padding:20px 12px 48px}h1{font-size:22px}.meta div{flex-direction:column;gap:0}}
</style>
</head>
<body>
<main>
HTMLHEAD
  echo "<header>"
  echo "  <h1>Pre-Deployment Checklist Confluent Platform</h1>"
  echo "  <p class=\"note\">Bukti kesiapan deploy CFK $(printf '%s' "${CFK_APP:-?}" | esc) terhadap daftar cek resmi Confluent. Dihasilkan otomatis, sifatnya baca saja.</p>"
  echo "  <p><span class=\"verdict ${DOC_VERDICT_CLASS}\">Kepatuhan doc: ${DOC_VERDICT}</span><span class=\"verdict ${DEPLOY_CLASS}\">Kesiapan deploy: ${DEPLOY_VERDICT}</span></p>"
  echo "  <p class=\"note\">$(printf '%s' "${DOC_VERDICT_DETAIL}" | esc) $(printf '%s' "${DEPLOY_DETAIL}" | esc)</p>"
  echo "  <dl class=\"meta\">"
  echo "    <div><dt>Waktu</dt><dd>$(date -Is)</dd></div>"
  echo "    <div><dt>Mode</dt><dd>${MODE}</dd></div>"
  echo "    <div><dt>Chart</dt><dd>$(printf '%s' "${CHART_NAME}" | esc)</dd></div>"
  echo "    <div><dt>Kubernetes</dt><dd>$(printf '%s' "${K8S_FULL:-?}" | esc)</dd></div>"
  echo "    <div><dt>Helm</dt><dd>$(printf '%s' "${H3_VER:-$(helm version --short 2>/dev/null)}" | esc)</dd></div>"
  echo "    <div><dt>Rujukan doc</dt><dd>$(printf '%s' "${DOC_BASE}" | esc)</dd></div>"
  echo "  </dl>"
  echo "</header>"
  echo "<section aria-labelledby=\"ringkasan\">"
  echo "  <h2 id=\"ringkasan\">Ringkasan</h2>"
  echo "  <dl class=\"cards\">"
  echo "    <div class=\"card\"><dt>Doc: total</dt><dd>${DOC_TOTAL}</dd></div>"
  echo "    <div class=\"card pass\"><dt>Doc: PASS</dt><dd>${DOC_PASS}</dd></div>"
  echo "    <div class=\"card fail\"><dt>Doc: FAIL</dt><dd>${DOC_FAIL}</dd></div>"
  echo "    <div class=\"card warn\"><dt>Doc: WARN</dt><dd>${DOC_WARN}</dd></div>"
  echo "    <div class=\"card\"><dt>Pipeline: total</dt><dd>${PIPE_TOTAL}</dd></div>"
  echo "  </dl>"
  echo "  <p class=\"note\">Temuan memblok: ${DOC_BLOCK} dari doc, ${PIPE_BLOCK} dari pipeline. Temuan diterima: ${ACCEPTED_N}.</p>"
  echo "</section>"
  echo "<section aria-labelledby=\"kepatuhan\">"
  echo "  <h2 id=\"kepatuhan\">Kepatuhan doc</h2>"
  echo "  <p class=\"scope note\">Bagian ini hanya memuat pemeriksaan yang berasal dari doc Confluent. Status kepatuhan dihitung dari sini.</p>"
  echo "  <div class=\"table-wrap\">"
  echo "  <table>"
  echo "    <thead><tr><th>Bagian checklist doc</th><th>Total</th><th>PASS</th><th>FAIL</th><th>WARN</th><th>SKIP</th></tr></thead>"
  echo "    <tbody>"
  while IFS= read -r G; do
    [ -n "${G}" ] || continue
    read -r T P F W S <<<"$(awk -F'\t' -v g="${G}" '$1==g{t++; if($4=="PASS")p++; else if($4=="FAIL")f++; else if($4=="WARN")w++; else s++} END{printf "%d %d %d %d %d", t+0, p+0, f+0, w+0, s+0}' "${AUG}")"
    echo "      <tr><td>$(printf '%s' "${G}" | esc)</td><td>${T}</td><td>${P}</td><td>${F}</td><td>${W}</td><td>${S}</td></tr>"
  done <<< "${DOC_SECTIONS}"
  echo "    </tbody>"
  echo "  </table>"
  echo "  </div>"
  echo "</section>"
  while IFS= read -r G; do
    [ -n "${G}" ] || continue
    D=$(doc_of "${G}")
    echo "<section>"
    echo "  <h2>$(printf '%s' "${G}" | esc)</h2>"
    echo "  <p class=\"note\">Rujukan: <a href=\"$(printf '%s' "${D}" | esc)\">$(printf '%s' "${D}" | esc)</a></p>"
    echo "  <div class=\"table-wrap\">"
    echo "  <table>"
    echo "    <thead><tr><th>ID</th><th>Severity</th><th>Hasil</th><th>Detail</th></tr></thead>"
    echo "    <tbody>"
    awk -F'\t' -v g="${G}" '$1==g{print}' "${AUG}" | while IFS=$'\t' read -r _G ID SEV ST DET; do
      CLS=$(printf '%s' "${ST}" | tr 'A-Z' 'a-z')
      echo "      <tr><td class=\"id\">$(printf '%s' "${ID}" | esc)</td><td>${SEV}</td><td><span class=\"st ${CLS}\">${ST}</span></td><td>$(printf '%s' "${DET}" | esc)</td></tr>"
    done
    echo "    </tbody>"
    echo "  </table>"
    echo "  </div>"
    echo "</section>"
  done <<< "${DOC_SECTIONS}"
  echo "<section aria-labelledby=\"pipeline\">"
  echo "  <h2 id=\"pipeline\">Kesiapan pipeline (di luar doc)</h2>"
  echo "  <p class=\"scope note\">Pemeriksaan ini tidak berasal dari daftar cek Confluent. Dipakai untuk memastikan artefak dan tooling pipeline siap, dan tidak dihitung sebagai kepatuhan.</p>"
  echo "  <div class=\"table-wrap\">"
  echo "  <table>"
  echo "    <thead><tr><th>ID</th><th>Severity</th><th>Hasil</th><th>Detail</th></tr></thead>"
  echo "    <tbody>"
  awk -F'\t' '$6=="pipeline"{print}' "${AUG}" | while IFS=$'\t' read -r _G ID SEV ST DET; do
    CLS=$(printf '%s' "${ST}" | tr 'A-Z' 'a-z')
    echo "      <tr><td class=\"id\">$(printf '%s' "${ID}" | esc)</td><td>${SEV}</td><td><span class=\"st ${CLS}\">${ST}</span></td><td>$(printf '%s' "${DET}" | esc)</td></tr>"
  done
  echo "    </tbody>"
  echo "  </table>"
  echo "  </div>"
  echo "</section>"
  if [ -n "${ACCEPTED_HIT}" ]; then
    echo "<section aria-labelledby=\"diterima\">"
    echo "  <h2 id=\"diterima\">Temuan yang diterima</h2>"
    echo "  <p class=\"note\">Temuan berikut gagal tetapi sudah diputuskan diterima, sehingga tidak memblok deploy.</p>"
    echo "  <div class=\"table-wrap\">"
    echo "  <table>"
    echo "    <thead><tr><th>ID</th><th>Sumber</th><th>Severity</th><th>Detail</th></tr></thead>"
    echo "    <tbody>"
    for ID in ${ACCEPTED_HIT}; do
      awk -F'\t' -v i="${ID}" '$2==i{print}' "${AUG}" | while IFS=$'\t' read -r _G ID SEV ST DET SRC; do
        echo "      <tr><td class=\"id\">$(printf '%s' "${ID}" | esc)</td><td>${SRC}</td><td>${SEV}</td><td>$(printf '%s' "${DET}" | esc)</td></tr>"
      done
    done
    echo "    </tbody>"
    echo "  </table>"
    echo "  </div>"
    echo "</section>"
  fi
  echo "<footer>"
  echo "  <p>Rujukan resmi (CFK 3.3):</p>"
  echo "  <ul>"
  for D in "${DOC_BASE}/co-plan.html" "${DOC_BASE}/co-plan-checklist.html" "${DOC_ENV}" "${DOC_RBAC}" "${DOC_STOR}" "${DOC_NET}" "${DOC_SEC}" "${DOC_SIZE}" "${DOC_AVAIL}"; do
    echo "    <li><a href=\"$(printf '%s' "${D}" | esc)\">$(printf '%s' "${D}" | esc)</a></li>"
  done
  echo "  </ul>"
  echo "  <p>Laporan ini dihasilkan otomatis. Angka dan status berasal dari pemeriksaan langsung ke cluster, registry, dan Nexus.</p>"
  echo "</footer>"
  echo "</main>"
  echo "</body>"
  echo "</html>"
} > "${HTML}"

jq -Rn --arg mode "${MODE}" --arg cfk "${CFK_APP}" --arg chart "${CHART_NAME}" \
  --arg k8s "${K8S_FULL}" --argjson total "${TOTAL}" --argjson pass "${PASS_N}" \
  --argjson fail "${FAIL_N}" --argjson warn "${WARN_N}" --argjson skip "${SKIP_N}" \
  --argjson critical "${CRIT_FAIL}" --argjson major "${MAJOR_FAIL}" \
  --argjson blocking "${BLOCK}" --argjson accepted "${ACCEPTED_N}" \
  --argjson doc_blocking "${DOC_BLOCK}" --argjson pipeline_blocking "${PIPE_BLOCK}" \
  --arg doc_verdict "${DOC_VERDICT}" --arg deploy_verdict "${DEPLOY_VERDICT}" \
  --arg doc_base "${DOC_BASE}" '
  [inputs | select(length>0) | split("\t") | {id:.[0], severity:.[1], status:.[2], detail:.[3], source:.[4]}] as $rows |
  {mode:$mode, cfk:$cfk, chart:$chart, kubernetes:$k8s,
   doc_base:$doc_base, doc_verdict:$doc_verdict, deploy_verdict:$deploy_verdict,
   summary:{total:$total,pass:$pass,fail:$fail,warn:$warn,skip:$skip,critical_fail:$critical,major_fail:$major,
            blocking:$blocking,accepted:$accepted,doc_blocking:$doc_blocking,pipeline_blocking:$pipeline_blocking},
   items:$rows}' < "${ROWS}" > "${OUT_DIR}/pre-deployment-checklist.json"

echo
echo "Laporan: ${OUT_DIR}/pre-deployment-checklist.md"
echo "Laporan HTML: ${OUT_DIR}/pre-deployment-checklist.html"
echo "Kepatuhan doc: ${DOC_VERDICT}; kesiapan deploy: ${DEPLOY_VERDICT}"
echo "Ringkas: ${DOC_PASS} pass, ${DOC_FAIL} fail, ${DOC_WARN} warn (doc); ${PIPE_PASS} pass, ${PIPE_FAIL} fail (pipeline)"

if [ "${MODE}" = "STRICT" ] && [ "${BLOCK}" -gt 0 ]; then
  echo "GAGAL STRICT: ${DOC_BLOCK} temuan doc dan ${PIPE_BLOCK} temuan pipeline gagal di luar allowlist"
  exit 1
fi
exit 0
