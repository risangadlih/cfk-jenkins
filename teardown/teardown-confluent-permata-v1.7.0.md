# Runbook Teardown Confluent Platform on Kubernetes: v1.7.0

- reference: ../runbook-confluent-v1.7.0.md
- reference: ./../../docs/RULES.md
- reference: ../jenkins/Jenkinsfile-confluent-permata-teardown

---

# Section 0 Kondisi awal

```bash
source /home/cflt_adm/projects/confluent-permata/.env.permata
kubectl -n "${NAMESPACE}" get pods,pvc,configmaps,secrets
kubectl -n "${NAMESPACE}" get secret confluent-registry 2>/dev/null || echo "confluent-registry tidak ada"
helm list -n "${NAMESPACE}" 2>/dev/null || echo "tidak ada release di ${NAMESPACE}"
kubectl get pv -o custom-columns=NAME:.metadata.name,PHASE:.status.phase,NS:.spec.claimRef.namespace
# ekspektasi: manifest awal tercatat sebelum aksi destruktif
```

---

# Section 1 BEFORE

```bash
source /home/cflt_adm/projects/confluent-permata/.env.permata
kubectl -n "${NAMESPACE}" get kafka,kraftcontroller,connect,schemaregistry,ksqldb,controlcenter
kubectl -n "${NAMESPACE}" get svc,pvc -o wide
kubectl get pv -o custom-columns=NAME:.metadata.name,PHASE:.status.phase,NS:.spec.claimRef.namespace
# ekspektasi: semua resource aktif dan PV milik namespace terdokumentasi
```

---

# Section 2 Teardown via Jenkins (DELETE)

> **Peringatan:** mode DELETE menghapus semua resource Confluent, PVC, dan namespace. Tidak bisa dibatalkan. Jalankan hanya setelah build deploy lama tidak dipakai.

```bash
source /home/cflt_adm/projects/confluent-permata/.env.permata
echo "CONFIRM=DELETE akan menghapus CR, secret, PVC, dan namespace ${NAMESPACE}"
read -r -p "Ketik DELETE untuk konfirmasi: " INPUT
if [ "${INPUT}" != "DELETE" ]; then
  echo "BATAL: input bukan DELETE"
  exit 0
fi
curl -s -u "${JENKINS_ADMIN_USER}:${JENKINS_ADMIN_PASS}" \
  "http://127.0.0.1:18090/job/confluent-permata-teardown/buildWithParameters" \
  --data "TEARDOWN_CONFIRM=DELETE"
# ekspektasi: build diantrikan di Jenkins dengan parameter DELETE
```

```bash
source /home/cflt_adm/projects/confluent-permata/.env.permata
MAX_WAIT=600
WAITED=0
while [ "${WAITED}" -lt "${MAX_WAIT}" ]; do
  STATUS=$(curl -s -u "${JENKINS_ADMIN_USER}:${JENKINS_ADMIN_PASS}" \
    "http://127.0.0.1:18090/job/confluent-permata-teardown/lastBuild/api/json" \
    | grep -o '"result":"[A-Z]*"' | cut -d'"' -f4)
  if [ "${STATUS}" = "SUCCESS" ]; then
    echo "BUILD DELETE: SUCCESS"
    break
  fi
  if [ "${STATUS}" = "FAILURE" ] || [ "${STATUS}" = "ABORTED" ]; then
    echo "BUILD DELETE: ${STATUS}"
    curl -s -u "${JENKINS_ADMIN_USER}:${JENKINS_ADMIN_PASS}" \
      "http://127.0.0.1:18090/job/confluent-permata-teardown/lastBuild/consoleText" | tail -40
    break
  fi
  sleep 10
  WAITED=$((WAITED + 10))
done
# ekspektasi: BUILD DELETE: SUCCESS dalam batas 600 detik
```

```bash
source /home/cflt_adm/projects/confluent-permata/.env.permata
curl -s -u "${JENKINS_ADMIN_USER}:${JENKINS_ADMIN_PASS}" \
  "http://127.0.0.1:18090/job/confluent-permata-teardown/lastBuild/consoleText" \
  | grep -v '^\[8mha' > /home/cflt_adm/projects/confluent-permata/teardown/delete-console.log
grep -E "VERIFIKASI BERSIH|GAGAL:" /home/cflt_adm/projects/confluent-permata/teardown/delete-console.log
# ekspektasi: VERIFIKASI BERSIH; tanpa baris GAGAL:
```

---

# Section 3 Verifikasi hasil teardown

```bash
source /home/cflt_adm/projects/confluent-permata/.env.permata
kubectl get ns "${NAMESPACE}" 2>&1 || echo "namespace ${NAMESPACE} sudah hilang"
kubectl get pv -o custom-columns=NAME:.metadata.name,PHASE:.status.phase,NS:.spec.claimRef.namespace
kubectl get pv -o jsonpath='{range .items[?(@.status.phase=="Released")]}{.metadata.name}{"\n"}{end}' | wc -l
# ekspektasi: namespace NotFound; 0 PV Released
```

```bash
source /home/cflt_adm/projects/confluent-permata/.env.permata
# Traefik dan Jenkins tetap aktif: teardown hanya menghapus beban Confluent.
kubectl -n "${TRAEFIK_NAMESPACE}" get deployment traefik
kubectl -n "${JENKINS_NAMESPACE}" get statefulset jenkins
curl -sk -o /dev/null -w "dashboard:%{http_code}\n" "https://traefik.${DOMAIN}/dashboard/"
curl -sk -o /dev/null -w "jenkins:%{http_code}\n" "https://jenkins.${DOMAIN}/login"
# ekspektasi: deployment/statefulset tersedia; dashboard 401; jenkins 200
```

---

# Section 4 Reset opsional: Traefik dan Jenkins

> Section ini TIDAK dijalankan via Jenkins. Jalankan manual dari host. Menghapus Jenkins menghapus PVC dan riwayat build.
> Ceph RBD tidak dihapus di sini. Teardown Ceph ada di runbook v2.7.0 Section 7.4.

```bash
source /home/cflt_adm/projects/confluent-permata/.env.permata
helm uninstall traefik -n "${TRAEFIK_NAMESPACE}" || true
kubectl delete ns "${TRAEFIK_NAMESPACE}" --wait=false || true
helm uninstall jenkins -n "${JENKINS_NAMESPACE}" || true
kubectl -n "${JENKINS_NAMESPACE}" delete pvc jenkins --wait=false || true
kubectl delete ns "${JENKINS_NAMESPACE}" --wait=false || true
kubectl get storageclass ceph-rbd
# ekspektasi: namespace traefik dan jenkins terhapus, StorageClass ceph-rbd tetap ada
```

---

# Section 5 AFTER

```bash
source /home/cflt_adm/projects/confluent-permata/.env.permata
kubectl get ns | grep -E "${NAMESPACE}|${TRAEFIK_NAMESPACE}|${JENKINS_NAMESPACE}|${CEPH_NAMESPACE}" || true
kubectl get pvc -A | grep -E "${NAMESPACE}|${JENKINS_NAMESPACE}" || true
kubectl get pv -o custom-columns=NAME:.metadata.name,PHASE:.status.phase,NS:.spec.claimRef.namespace | grep -E "Released|${NAMESPACE}" || echo "PV bersih"
# ekspektasi: hanya namespace infra yang diminta tetap ada; tidak ada PV Released
```
