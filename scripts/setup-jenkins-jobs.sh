#!/usr/bin/env bash
# setup-jenkins-jobs.sh - Buat atau update 5 job pipeline Confluent Permata.
# Jalankan dari host yang bisa mengakses Jenkins dan memiliki .env.permata.
# Prasyarat: bare repo pipeline sudah disinkronkan (scripts/sync-pipeline-repo.sh).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"
# shellcheck source=/dev/null
. "${PROJECT_DIR}/.env.permata"
JENKINS_URL="${JENKINS_URL_OVERRIDE:-$JENKINS_URL}"
JENKINS_ADMIN_USER="admin"
JENKINS_ADMIN_PASS="$(kubectl -n "${JENKINS_NAMESPACE:-jenkins}" exec jenkins-0 -c jenkins -- cat /run/secrets/additional/chart-admin-password)"

: "${JENKINS_URL:?JENKINS_URL wajib diisi}"

SCM_BASE="${PIPELINE_SCM_DIR:-/opt/confluent-permata}"
SCM_URL="file://${SCM_BASE}/pipeline-repo/confluent-permata.git"
AUTH=(-sk -u "${JENKINS_ADMIN_USER}:${JENKINS_ADMIN_PASS}")
COOKIE="/tmp/jenkins-jobs-cookie-$$"
rm -f "${COOKIE}"

crumb() {
  curl "${AUTH[@]}" -c "${COOKIE}" -m 15 "${JENKINS_URL}/crumbIssuer/api/json" 2>/dev/null \
    | python3 -c 'import sys,json
try:
  d=json.load(sys.stdin); print(d["crumbRequestField"]+":"+d["crumb"])
except Exception:
  pass'
}

CRUMB=$(crumb)
post() {
  local URL=$1 FILE=$2
  if [ -n "${CRUMB}" ]; then
    curl "${AUTH[@]}" -b "${COOKIE}" -m 30 -H "${CRUMB}" -H 'Content-Type: application/xml' \
      --data-binary "@${FILE}" "${URL}"
  else
    curl "${AUTH[@]}" -b "${COOKIE}" -m 30 -H 'Content-Type: application/xml' \
      --data-binary "@${FILE}" "${URL}"
  fi
}

# $1 nama job, $2 script path, $3 deskripsi job, $4 nama parameter,
# $5 default, $6 deskripsi parameter.
job_xml() {
  local NAME=$1 SCRIPT=$2 DESC=$3 PARAM=$4 DEFAULT=$5 PARAM_DESC=$6
  cat <<EOF
<?xml version="1.1" encoding="UTF-8"?>
<flow-definition plugin="workflow-job">
  <description>${DESC}</description>
  <keepDependencies>false</keepDependencies>
  <properties>
    <hudson.model.ParametersDefinitionProperty>
      <parameterDefinitions>
        <hudson.model.StringParameterDefinition>
          <name>${PARAM}</name>
          <description>${PARAM_DESC}</description>
          <defaultValue>${DEFAULT}</defaultValue>
          <trim>false</trim>
        </hudson.model.StringParameterDefinition>
        <hudson.model.StringParameterDefinition>
          <name>PROJECT_DIR</name>
          <description>Lokasi aset di PVC Jenkins.</description>
          <defaultValue>/opt/confluent-permata</defaultValue>
          <trim>false</trim>
        </hudson.model.StringParameterDefinition>
      </parameterDefinitions>
    </hudson.model.ParametersDefinitionProperty>
    <jenkins.model.BuildDiscarderProperty>
      <strategy class="hudson.tasks.LogRotator">
        <daysToKeep>-1</daysToKeep>
        <numToKeep>20</numToKeep>
        <artifactDaysToKeep>-1</artifactDaysToKeep>
        <artifactNumToKeep>5</artifactNumToKeep>
        <removeLastBuild>false</removeLastBuild>
      </strategy>
    </jenkins.model.BuildDiscarderProperty>
    <org.jenkinsci.plugins.workflow.job.properties.DisableConcurrentBuildsJobProperty>
      <abortPrevious>false</abortPrevious>
    </org.jenkinsci.plugins.workflow.job.properties.DisableConcurrentBuildsJobProperty>
  </properties>
  <definition class="org.jenkinsci.plugins.workflow.cps.CpsScmFlowDefinition" plugin="workflow-cps">
    <scm class="hudson.plugins.git.GitSCM" plugin="git">
      <configVersion>2</configVersion>
      <userRemoteConfigs>
        <hudson.plugins.git.UserRemoteConfig>
          <url>${SCM_URL}</url>
        </hudson.plugins.git.UserRemoteConfig>
      </userRemoteConfigs>
      <branches>
        <hudson.plugins.git.BranchSpec>
          <name>*/master</name>
        </hudson.plugins.git.BranchSpec>
      </branches>
      <doGenerateSubmoduleConfigurations>false</doGenerateSubmoduleConfigurations>
      <submoduleCfg class="empty-list"/>
      <extensions/>
    </scm>
    <scriptPath>${SCRIPT}</scriptPath>
    <lightweight>true</lightweight>
  </definition>
  <triggers/>
  <disabled>false</disabled>
</flow-definition>
EOF
}

create_or_update() {
  local NAME=$1 SCRIPT=$2 DESC=$3 PARAM=$4 DEFAULT=$5 PARAM_DESC=$6
  local TMP CODE
  TMP=$(mktemp)
  job_xml "${NAME}" "${SCRIPT}" "${DESC}" "${PARAM}" "${DEFAULT}" "${PARAM_DESC}" > "${TMP}"
  CODE=$(curl "${AUTH[@]}" -b "${COOKIE}" -m 15 -o /dev/null -w '%{http_code}' "${JENKINS_URL}/job/${NAME}/api/json" || true)
  if [ "${CODE}" = "200" ]; then
    echo "UPDATE ${NAME}"
    post "${JENKINS_URL}/job/${NAME}/config.xml" "${TMP}"
  else
    echo "CREATE ${NAME}"
    post "${JENKINS_URL}/createItem?name=${NAME}" "${TMP}"
  fi
  rm -f "${TMP}"
}

create_or_update "infra-permata-deploy" \
  "jenkins/Jenkinsfile-infra-permata-deploy" \
  "Deploy infra dasar Permata" \
  "INFRA_CONFIRM" "PLAN" \
  "PLAN cek aset dan status. APPLY pasang pull-secret, Calico, cert-manager, local-path, Traefik."

create_or_update "infra-permata-teardown" \
  "jenkins/Jenkinsfile-infra-permata-teardown" \
  "Teardown infra dasar Permata" \
  "INFRA_TEARDOWN_CONFIRM" "DRY-RUN" \
  "DRY-RUN snapshot. DELETE hapus Traefik dan cert-manager. local-path tetap. DELETE-CNI hapus Calico juga."

create_or_update "confluent-permata-deploy" \
  "jenkins/Jenkinsfile-confluent-permata-deploy" \
  "Deploy Confluent Permata" \
  "DEPLOY_CONFIRM" "PLAN" \
  "PLAN validasi env, CR, dan aset. APPLY deploy operator, Kafka/KRaft, komponen, routing, functional test."

create_or_update "confluent-permata-teardown" \
  "jenkins/Jenkinsfile-confluent-permata-teardown" \
  "Teardown Confluent Permata" \
  "TEARDOWN_CONFIRM" "DRY-RUN" \
  "DRY-RUN snapshot. DELETE hapus Confluent, namespace, PVC, PV."

create_or_update "confluent-permata-akses-testing" \
  "jenkins/Jenkinsfile-confluent-permata-akses-testing" \
  "Uji akses Confluent Permata" \
  "AKSES_CONFIRM" "RUN" \
  "RUN uji akses read-only, tidak mengubah cluster."

create_or_update "confluent-permata-monitoring" \
  "jenkins/Jenkinsfile-confluent-permata-monitoring" \
  "Prometheus dan Grafana untuk Confluent Permata" \
  "MONITORING_CONFIRM" "PLAN" \
  "PLAN render dan validasi. APPLY pasang Prometheus, Grafana, dan route."

create_or_update "confluent-pre-deployment-checklist" \
  "jenkins/Jenkinsfile-confluent-pre-deployment-checklist" \
  "Cek kesiapan deploy CFK sesuai doc Confluent. Read-only, tanpa apply." \
  "CHECK_MODE" "REPORT" \
  "REPORT kumpulkan temuan. STRICT gagal bila ada CRITICAL atau MAJOR gagal."

echo "Selesai. Cek: ${JENKINS_URL}/api/json?tree=jobs[name]"
