#!/usr/bin/env bash
# jenkins-build.sh - Trigger job Jenkins dan tunggu hasilnya.
# Pemakaian: bash scripts/jenkins-build.sh <job> <PARAM> <VALUE> [WAIT=1]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"
# shellcheck source=/dev/null
. "${PROJECT_DIR}/.env.permata"
JENKINS_URL="${JENKINS_URL_OVERRIDE:-$JENKINS_URL}"
JENKINS_ADMIN_USER="admin"
JENKINS_ADMIN_PASS="$(kubectl -n "${JENKINS_NAMESPACE:-jenkins}" exec jenkins-0 -c jenkins -- cat /run/secrets/additional/chart-admin-password)"

JOB="${1:?job wajib}"
PARAM="${2:-}"
VALUE="${3:-}"
WAIT="${WAIT:-1}"
AUTH=(-sk -u "${JENKINS_ADMIN_USER}:${JENKINS_ADMIN_PASS}")
COOKIE="/tmp/jenkins-build-cookie-$$"
rm -f "${COOKIE}"

CRUMB=$(curl "${AUTH[@]}" -c "${COOKIE}" -m 15 "${JENKINS_URL}/crumbIssuer/api/json" 2>/dev/null \
  | python3 -c 'import sys,json
try:
  d=json.load(sys.stdin); print(d["crumbRequestField"]+":"+d["crumb"])
except Exception:
  pass' || true)

PREV=$(curl "${AUTH[@]}" -b "${COOKIE}" -m 15 "${JENKINS_URL}/job/${JOB}/lastBuild/api/json" 2>/dev/null \
  | python3 -c 'import sys,json
try: print(json.load(sys.stdin).get("number",0))
except Exception: print(0)' || echo 0)

if [ -n "${PARAM}" ]; then
  URL="${JENKINS_URL}/job/${JOB}/buildWithParameters?${PARAM}=${VALUE}"
else
  URL="${JENKINS_URL}/job/${JOB}/build"
fi
if [ -n "${CRUMB}" ]; then
  CODE=$(curl "${AUTH[@]}" -b "${COOKIE}" -m 30 -H "${CRUMB}" -X POST "${URL}" -o /dev/null -w '%{http_code}')
else
  CODE=$(curl "${AUTH[@]}" -b "${COOKIE}" -m 30 -X POST "${URL}" -o /dev/null -w '%{http_code}')
fi
case "${CODE}" in 200|201|202) : ;; *) echo "GAGAL trigger ${JOB}: HTTP ${CODE}" >&2; exit 1 ;; esac
echo "Trigger ${JOB} ${PARAM}=${VALUE}"

[ "${WAIT}" = "1" ] || exit 0

for i in $(seq 1 240); do
  RESULT=$(curl "${AUTH[@]}" -m 15 "${JENKINS_URL}/job/${JOB}/lastBuild/api/json?tree=number,building,result" \
    | python3 -c 'import sys,json
try:
  d=json.load(sys.stdin); print("%s %s %s" % (d.get("number"), d.get("building"), d.get("result")))
except Exception:
  print("0 True None")' || echo "0 True None")
  NUM=$(echo "${RESULT}" | awk '{print $1}')
  BUILDING=$(echo "${RESULT}" | awk '{print $2}')
  STATE=$(echo "${RESULT}" | awk '{print $3}')
  if [ "${NUM}" -le "${PREV}" ] 2>/dev/null; then
    sleep 5
    continue
  fi
  echo "build #${NUM} building=${BUILDING} result=${STATE}"
  if [ "${BUILDING}" = "False" ] && [ "${STATE}" != "None" ]; then
    echo "URL: ${JENKINS_URL}/job/${JOB}/${NUM}/"
    [ "${STATE}" = "SUCCESS" ] || exit 1
    exit 0
  fi
  sleep 15
done
echo "GAGAL: timeout menunggu ${JOB}" >&2
exit 1
