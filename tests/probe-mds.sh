#!/bin/sh
# probe-mds.sh - cek token login + akses MDS REST dari dalam cluster.
# Pakai: kubectl -n NS exec -i schemaregistry-0 -c schemaregistry -- sh -s < tests/probe-mds.sh
P="$1"
U="${RBAC_PRINCIPAL:-cflt_adm}"
NS="${NAMESPACE:-epslog}"
K="https://kafka.${NS}.svc.cluster.local:8090"
echo "login-mds: $(curl -sk -o /tmp/tok.json -w '%{http_code}' -u "${U}:${P}" -X POST "${K}/tokens")"
T=$(grep -o '"token":"[^"]*"' /tmp/tok.json | cut -d'"' -f4)
echo "token-len: ${#T}"
if [ -n "$T" ]; then
  echo "clusters-get: $(curl -sk -o /dev/null -w '%{http_code}' -H "Authorization: AL$T" "${K}/kafka/v3/clusters")"
  echo "apispec-get: $(curl -sk -o /dev/null -w '%{http_code}' -H "Authorization: AL$T" "${K}/security/apiSpecData")"
fi
