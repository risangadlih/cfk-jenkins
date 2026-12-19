#!/usr/bin/env bash
# dev-lock.sh - Kunci lintas job untuk state RBAC confluent-dev.
# Job RBAC dan functional testing tidak boleh mengubah rolebinding bersamaan.
# Kunci = ConfigMap di namespace target; TTL mencegah kunci yatim memblokir.
# Pakai: NAMESPACE=confluent-dev BUILD_TAG=... dev-lock.sh acquire|release|status
set -euo pipefail

MODE="${1:-}"
NS="${NAMESPACE:?NAMESPACE wajib}"
HOLDER="${BUILD_TAG:?BUILD_TAG wajib}"
CM="confluent-dev-rbac-lock"
TTL="${LOCK_TTL:-3600}"

holder() { kubectl -n "${NS}" get configmap "${CM}" -o jsonpath='{.data.holder}' 2>/dev/null || true; }
stamp() { kubectl -n "${NS}" get configmap "${CM}" -o jsonpath='{.data.acquired}' 2>/dev/null || true; }

case "${MODE}" in
  acquire)
    for _ in $(seq 1 120); do
      if kubectl -n "${NS}" create configmap "${CM}" \
          --from-literal=holder="${HOLDER}" --from-literal=acquired="$(date +%s)" >/dev/null 2>&1; then
        echo "LOCK-OK: ${HOLDER}"
        exit 0
      fi
      ACQ=$(stamp)
      if [ -n "${ACQ}" ] && [ $(( $(date +%s) - ACQ )) -gt "${TTL}" ]; then
        echo "LOCK-STALE: $(holder) sejak ${ACQ}, dihapus"
        kubectl -n "${NS}" delete configmap "${CM}" --ignore-not-found >/dev/null
        continue
      fi
      echo "LOCK-TUNGGU: dipegang $(holder) (${ACQ:-tanpa timestamp})"
      sleep 5
    done
    echo "GAGAL: lock ${CM} tidak didapat dalam 10 menit"
    exit 1
    ;;
  release)
    if [ "$(holder)" = "${HOLDER}" ]; then
      kubectl -n "${NS}" delete configmap "${CM}" --ignore-not-found >/dev/null
      echo "LOCK-RELEASE: ${HOLDER}"
    else
      echo "LOCK-RELEASE dilewati: dipegang $(holder)"
    fi
    ;;
  status)
    kubectl -n "${NS}" get configmap "${CM}" -o yaml 2>/dev/null || echo "LOCK-BEBAS"
    ;;
  *)
    echo "Pakai: $0 acquire|release|status"
    exit 2
    ;;
esac
