# Runbook Confluent Dev: v0.1.3

# Section 0 Persiapan

Referensi:
- https://docs.confluent.io/operator/3.3/co-supported-environments.html
- https://www.jenkins.io/doc/pipeline/steps/kubernetes/

## 0.0 Prasyarat platform

- Disediakan tim platform sebelum operator mulai: Kubernetes, Jenkins, Nexus, StorageClass.
- Container image disimpan di Nexus. GitHub hanya menyimpan Dockerfile dan README.

Ekspektasi:

- Cluster, Jenkins, Nexus, dan StorageClass tersedia.

## 0.1 Sertifikat PKI

- Ajukan CSR, terima tiga file: `fullchain.pem`, `cacerts.pem`, `privkey.pem`.

Langkah:

1. Pastikan `TLS_MODE=external-pki` di `env/.env.dev.template`.
2. Jalankan `create-csr.sh`.
3. Kirim `certs/<DOMAIN>.csr` ke PKI.
4. Terima tiga file dan simpan di `certs/`.

```bash
cd /home/cflt_adm/projects/confluent-permata/dev
ENVFILE=env/.env.dev.template bash scripts/create-csr.sh
openssl req -in certs/confluent-dev.playground.id.csr -noout -subject -text | grep -A6 "Subject Alternative Name"
# ekspektasi: CSR-SIAP, SAN memuat *.confluent-dev.playground.id dan *.kafka.confluent-dev.svc.cluster.local
```

Langkah:

1. Validasi rantai dan kecocokan kunci.
2. Serahkan ke platform untuk membuat Secret per komponen.
3. Jalankan verifikasi.

```bash
cd /home/cflt_adm/projects/confluent-permata/dev
openssl verify -CAfile certs/cacerts.pem certs/fullchain.pem
openssl x509 -in certs/fullchain.pem -noout -modulus | openssl sha256
openssl rsa -in certs/privkey.pem -noout -modulus | openssl sha256
# ekspektasi: verify OK dan dua modulus sama
```

```bash
cd /home/cflt_adm/projects/confluent-permata/dev
ENVFILE=env/.env.dev.template bash scripts/verify-pki.sh
# ekspektasi: PKI-OK untuk setiap komponen dan PKI-VERIFY-SELESAI
```

Ekspektasi:

- Sekali sertifikat yang sama dipakai untuk delapan Secret komponen. Nama berbeda karena tiap CR merujuk nama berbeda, bukan karena sertifikatnya berbeda.
- Secret komponen `kafka-tls`, `kraftcontroller-tls`, `schemaregistry-tls`, `connect-tls`, `ksqldb-tls`, `controlcenter-tls`, `prometheus-tls`, `alertmanager-tls`, dan `rootca` dibuat platform di namespace dev.
- Secret `traefik-tls` dibuat pipeline: job `traefik-dev-deploy` menaruhnya di `traefik-dev` dan `jenkins`, job monitoring menaruhnya di `monitoring-dev`.
- Masing-masing secret komponen memuat `fullchain.pem`, `cacerts.pem`, `privkey.pem`.
- Prometheus dan Alertmanager tidak memakai mTLS, jadi tidak ada client certificate untuk keduanya.
- Tidak ada root CA private key di repo, Jenkins, atau cluster.

Referensi:
- https://docs.confluent.io/operator/3.3/co-manage-certificates.html
- https://github.com/confluentinc/confluent-kubernetes-examples/tree/master/security/production-secure-deploy

## 0.2 Image agent

- Tim platform, sekali per environment. Operator tidak membangun image.
- Image dibangun dari `assets/images/jenkins-agent/Dockerfile` di repo dev.

Langkah:

1. Siapkan build context.
2. Build dan push ke Nexus.
3. Verifikasi manifest di Nexus.

```bash
cd /home/cflt_adm/projects/confluent-permata/dev
mkdir -p work/agent-build
cp assets/tools/helm3/helm work/agent-build/
cp /usr/bin/kubectl /usr/bin/jq /usr/bin/envsubst /usr/bin/unzip work/agent-build/
cp /usr/lib64/libjq.so.1 /usr/lib64/libonig.so.5 work/agent-build/
work/agent-build/helm version --short
# ekspektasi: versi Helm 3.x tercetak
```

```bash
cd /home/cflt_adm/projects/confluent-permata/dev
sudo podman build -t lb-svr.playground.id:8082/jenkins/inbound-agent:cflt-tools \
  -f assets/images/jenkins-agent/Dockerfile work/agent-build
# ekspektasi: image cflt-tools terbentuk
```

```bash
cd /home/cflt_adm/projects/confluent-permata/dev
. /home/cflt_adm/projects/confluent-permata/.env.permata
printf %s "${REGISTRY_PASS}" | sudo podman login --tls-verify=false -u "${REGISTRY_USER:-admin}" --password-stdin lb-svr.playground.id:8082
sudo podman push --tls-verify=false lb-svr.playground.id:8082/jenkins/inbound-agent:cflt-tools
# ekspektasi: login sukses, push selesai tanpa error autentikasi
```

```bash
sudo skopeo inspect --tls-verify=false docker://lb-svr.playground.id:8082/jenkins/inbound-agent:cflt-tools | grep -E '"Name"|"Digest"'
# ekspektasi: Name memuat cflt-tools, Digest terisi
```

## 0.3 Pod template

Langkah:

1. Buka **Manage Jenkins > Clouds**.
2. Pada cloud Kubernetes, klik **Pod Templates**.
3. Buka template dengan label `cflt-agent`.
4. Isi **Docker Image** dengan `lb-svr.playground.id:8082/jenkins/inbound-agent:cflt-tools`.
5. Pastikan **Service Account** `jenkins`, volume PVC `confluent-project` pada `/opt/confluent-permata`, dan nodeSelector `cp-k8s-05.playground.id` tidak berubah.
6. Klik **Save**.
7. Bila Jenkins baru belum punya template, klik **Add Pod Template**, isi nama dan label `cflt-agent`, lalu field yang sama seperti langkah 4 dan 5.

Ekspektasi:

- Log job berikutnya menampilkan `image: "lb-svr.playground.id:8082/jenkins/inbound-agent:cflt-tools"`.

Referensi:
- https://plugins.jenkins.io/kubernetes/

## 0.4 Branch dev (lab)

Langkah:

1. Buka repository `risangadlih/cfk-jenkins`.
2. Klik **Settings**, lalu **Deploy keys**.
3. Klik key `cp-k8s-01-cfk-jenkins`.
4. Centang **Allow write access**.
5. Klik **Save**.

```bash
cd /home/cflt_adm/projects/confluent-permata/dev
git remote add origin git@github.com:risangadlih/cfk-jenkins.git 2>/dev/null || true
git status --short
git add -A
git commit -m "feat(dev): runbook dan aset environment dev" || echo "TIDAK-ADA-PERUBAHAN"
git fetch origin
git push -u origin dev
# ekspektasi: branch dev terkirim ke GitHub
```

```bash
git ls-remote --heads origin | grep -c 'refs/heads/dev'
# ekspektasi: 1, artinya branch dev ada di remote
```

## 0.5 Credential PAT GitHub

Langkah:

1. Verifikasi alamat email bila belum terverifikasi.
2. Klik foto profil di kanan atas, klik **Settings**.
3. Di sidebar kiri, klik **Developer settings**.
4. Di sidebar kiri, di bawah **Personal access tokens**, klik **Fine-grained tokens**.
5. Klik **Generate new token**.
6. Di **Token name**, isi `cfk-jenkins-dev`.
7. Opsional, di **Description**, isi `PAT untuk checkout Jenkins`.
8. Di **Resource owner**, pilih akun `risangadlih`.
9. Di **Expiration**, pilih 90 hari.
10. Di **Repository access**, pilih **Only select repositories**.
11. Di dropdown **Selected repositories**, pilih `risangadlih/cfk-jenkins`.
12. Di **Permissions**, pada bagian **Repository permissions**, klik **Add permission**.
13. Pada kolom pencarian, ketik **Contents**, lalu pilih **Contents**.
14. Set **Access** = **Read-only**, klik **Add**.
15. Klik **Generate token**.
16. Salin nilai token ke tempat aman; token tidak bisa dilihat lagi setelah halaman ditutup.

Langkah:

1. Buka Jenkins, klik **Manage Jenkins**.
2. Klik **Credentials**.
3. Klik **System**.
4. Klik **Global**.
5. Klik **Add Credentials**.
6. Pada **Select a type of credential**, pilih **Username and password**, klik **Next**.
7. Pada **Scope**, pilih **Global**.
8. Isi **Username** `x-access-token`.
9. Biarkan **Treat username as secret** tidak dicentang.
10. Isi **Password** dengan PAT.
11. Isi **ID** `github-cfk-jenkins-pat`.
12. Isi **Description** `PAT checkout repo cfk-jenkins`.
13. Klik **Create**.

Ekspektasi:

- Credential `github-cfk-jenkins-pat` tampil di daftar.
- PAT hanya membaca repo, tidak bisa push.
- Tanggal kedaluwarsa PAT dicatat untuk rotasi.

Referensi:
- https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/managing-your-personal-access-tokens
- https://docs.github.com/en/rest/authentication/permissions-required-for-fine-grained-personal-access-tokens?apiVersion=2026-03-10

## 0.6 Nilai environment dev lewat GitHub

1. Buka `https://github.com/risangadlih/cfk-jenkins`, branch `dev`.
2. Buka file `env/.env.dev.template`, klik ikon **pencil**.
3. Ganti nilai: `NAMESPACE`, `DOMAIN`, `INGRESS_VIP`, `TRAEFIK_NAMESPACE`, `MONITORING_NAMESPACE`, `STORAGE_CLASS`, `REGISTRY`, versi, dan nama node.
4. Baris tetap memakai placeholder. Nilainya diisi lewat credential `dev-secrets-env` pada 0.7.
5. Klik **Commit changes...**.
6. Di field **Commit message**, tulis pesan commit singkat.
7. Di bawah field, pilih radio **Commit directly to the dev branch**.
8. Klik **Commit changes**.
9. Cek daftar commit branch `dev`, commit baru tampil paling atas.

Ekspektasi:

- Commit tampil di branch `dev`.

Referensi:
- https://docs.github.com/en/repositories/working-with-files/managing-files/editing-files

## 0.7 Credential dev-secrets-env

1. Buat file `dev-secrets.env`, isi 13 baris di bawah, ganti `<PASSWORD>` dengan nilai nyata.

```bash
cd /home/cflt_adm/projects/confluent-permata/dev
grep -E "^export (NEXUS_PASS|REGISTRY_PASS|REGISTRY_LEGACY_PASS|LDAP_SEARCH_PASSWORD|KAFKA_PASS|MDS_ADMIN_PASS|SR_CLIENT_PASS|CONNECT_CLIENT_PASS|KSQL_CLIENT_PASS|C3_CLIENT_PASS|JENKINS_ADMIN_PASS|TRAEFIK_DASHBOARD_PASS|GRAFANA_ADMIN_PASS)=" env/.env.dev.template > env/dev-secrets.env
chmod 600 env/dev-secrets.env
grep -c '^export' env/dev-secrets.env
# ekspektasi: 13
```

2. Buka Jenkins, klik **Manage Jenkins**.
3. Klik **Credentials**.
4. Klik **System**.
5. Klik **Global**.
6. Klik **Add Credentials**.
7. Pada **Select a type of credential**, pilih **Secret file**, klik **Next**.
8. Pada **Scope**, pilih **Global**.
9. Pada **File**, klik **Choose File**, pilih `dev-secrets.env`.
10. Isi **ID** dengan `dev-secrets-env`.
11. Isi **Description** `Development environment credentials for the Confluent Platform deployment pipeline`.
12. Klik **Create**.
13. Hapus `env/dev-secrets.env` setelah upload.

Referensi:
- https://www.jenkins.io/doc/book/security/credentials/
- https://plugins.jenkins.io/credentials/

## 0.8 Buat 8 job dev

1. Buka **Jenkins > New Item**.
2. Isi **Enter an item name** sesuai tabel.
3. Pilih **Pipeline**, klik **OK**.
4. Centang **This project is parameterized**.
5. Klik **Add Parameter**, tambah **String Parameter** dengan **Name** `SECRETS_ID`, **Default Value** `dev-secrets-env`.
6. Klik **Add Parameter**, tambah **String Parameter** dengan **Name** `PROJECT_DIR`, **Default Value** `/opt/confluent-permata`.
7. Klik **Add Parameter**, tambah **Choice Parameter** untuk setiap nama di kolom parameter, **Choices** sesuai kolom nilai satu per baris.
8. Klik **Save**.
9. Pada **Pipeline**, pilih **Pipeline script from SCM**.
10. Pilih **SCM** = **Git**, isi **Repository URL** `https://github.com/risangadlih/cfk-jenkins.git`.
11. Pilih **Credentials** `github-cfk-jenkins-pat`, **Branch** `*/dev`.
12. Isi **Script Path** sesuai tabel.
13. Klik **Save**.
14. Ulangi untuk setiap baris tabel.

| Job | Script Path | Parameter | Nilai |
|---|---|---|---|
| `traefik-dev-deploy` | `jenkins/Jenkinsfile-traefik-dev-deploy` | `TRAEFIK_CONFIRM`, `K8S_MATRIX` | `PLAN`/`APPLY`, `STRICT`/`ALLOW-LAB` |
| `traefik-dev-teardown` | `jenkins/Jenkinsfile-traefik-dev-teardown` | `TRAEFIK_TEARDOWN_CONFIRM` | `DRY-RUN`, `DELETE` |
| `confluent-dev-deploy` | `jenkins/Jenkinsfile-confluent-dev-deploy` | `DEPLOY_CONFIRM` | `PLAN`, `APPLY` |
| `confluent-dev-teardown` | `jenkins/Jenkinsfile-confluent-dev-teardown` | `TEARDOWN_CONFIRM` | `DRY-RUN`, `DELETE` |
| `confluent-dev-functional-testing` | `jenkins/Jenkinsfile-confluent-dev-functional-testing` | `FUNCTIONAL_CONFIRM` | `RUN` |
| `confluent-pre-deployment-checklist` | `jenkins/Jenkinsfile-confluent-pre-deployment-checklist` | `CHECK_MODE` | `REPORT`, `STRICT` |
| `confluent-dev-monitoring-deploy` | `jenkins/Jenkinsfile-confluent-dev-monitoring-deploy` | `MONITORING_CONFIRM` | `PLAN`, `APPLY` |
| `confluent-dev-monitoring-teardown` | `jenkins/Jenkinsfile-confluent-dev-monitoring-teardown` | `MONITORING_TEARDOWN_CONFIRM` | `DRY-RUN`, `DELETE` |

Ekspektasi:

- Checkout job memakai HTTPS dan PAT, bukan SSH.
- File repo (`env`, `scripts`, `crds`, `values`, `tests`) dibaca dari checkout job, bukan dari PVC.
- Aset biner (`assets/charts`, `assets/tools/helm3`, `assets/plugins`) dibaca dari `${PROJECT_DIR}/assets`. Pastikan direktori itu terisi di agent.

## 0.9 Verifikasi delapan job dev

1. Buka dashboard Jenkins.
2. Pastikan delapan job dev tampil dengan nama sesuai tabel 0.8.
3. Buka tiap job, pastikan dua parameter String (`SECRETS_ID`, `PROJECT_DIR`) dan satu parameter Choice. `traefik-dev-deploy` punya dua Choice: `TRAEFIK_CONFIRM` dan `K8S_MATRIX`.

Ekspektasi:

- Delapan job dev tampil dan parameter sesuai.
- Checkout job memakai HTTPS dan PAT, bukan SSH.

## 0.10 Job pertama: preflight

- `env/.env.dev.template` adalah template nilai environment: non-rahasia terisi, baris placeholder. Pipeline menggabungkannya dengan credential `dev-secrets-env` menjadi envfile runtime.
- Image agent dan pod template disiapkan pada 0.2 dan 0.3. Pre-flight memverifikasi tool di dalam image.

1. Buka job `traefik-dev-deploy`.
2. Klik **Build with Parameters**.
3. Isi `TRAEFIK_CONFIRM` = `PLAN`.
4. Pastikan `PROJECT_DIR` = `/opt/confluent-permata` dan `SECRETS_ID` = `dev-secrets-env`.
5. Klik **Build**.
6. Klik **Console Output**, cek baris `Checkout`, artinya seluruh file repo tersalin ke workspace.
7. Cek baris `Envfile dirakit: 50 variabel`. Bila muncul `GAGAL: credential dev-secrets-env berisi N baris`, upload ulang file 13 baris di 0.7.
8. Cek baris `MATRIX-OK` atau `PERINGATAN` untuk versi Kubernetes.
9. Cek baris `PRE-FLIGHT OK`.
10. Pastikan baris itu memuat nilai namespace `confluent-dev`, bukan namespace lab.
11. Buka dashboard Jenkins, pastikan delapan job dev tampil.
12. Job lain di Jenkins dibiarkan. Penghapusannya Anda lakukan manual bila dibutuhkan, runbook ini tidak menyuruh menghapus.

Ekspektasi:

- Job `Success`.
- `PRE-FLIGHT OK` memuat versi Kubernetes, minimal tiga node Ready, StorageClass, Helm 3.x, direkomendasikan 3.22.1, image agent dev, RBAC ServiceAccount, LDAP reachable, dan namespace `confluent-dev`.
- Lab memakai Kubernetes di luar matriks, jadi pilih `K8S_MATRIX` = `ALLOW-LAB` dan cek baris `PERINGATAN`. Permata wajib `STRICT` dengan Kubernetes 1.31.
- Delapan job dev tampil di dashboard.
- Tanpa satu pun perintah terminal.

# Section 1 Bersihkan Lab

Referensi:
- https://kubernetes.io/docs/concepts/architecture/garbage-collection/

## 1.1 Teardown Confluent lab

- Khusus lab: section ini memakai terminal lab dan tidak dijalankan di permata.

```bash
# BEFORE: namespace confluent-permata masih ada dan dipakai lab
# ACTION: uninstall release helm dan hapus namespace
cd /home/cflt_adm/projects/confluent-permata/dev
for R in $(./assets/tools/helm3/helm list -n confluent-permata -q 2>/dev/null); do
  ./assets/tools/helm3/helm uninstall "$R" -n confluent-permata
done
kubectl delete namespace confluent-permata --ignore-not-found --timeout=600s
# ekspektasi: namespace confluent-permata hilang, Traefik lab tetap ada
```

Ekspektasi:

- Namespace confluent-permata hilang.
- Traefik lab tetap, karena Jenkins memakai route lab sampai traefik-dev siap.
- Jenkins masih bisa dibuka di `https://jenkins.permata.playground.id`.

## 1.2 Teardown monitoring lab

```bash
# BEFORE: namespace monitoring masih memuat Prometheus dan Grafana lab
# ACTION: uninstall release dan hapus namespace
cd /home/cflt_adm/projects/confluent-permata/dev
for R in $(./assets/tools/helm3/helm list -n monitoring -q 2>/dev/null); do
  ./assets/tools/helm3/helm uninstall "$R" -n monitoring
done
kubectl delete namespace monitoring --ignore-not-found --timeout=600s
# ekspektasi: namespace monitoring hilang
```

## 1.3 Sisa PV dan kapasitas

```bash
# data node dibersihkan manual di lab, tidak termasuk runbook ini
kubectl get pv --no-headers | awk '$5=="Released"{print $1}' | xargs -r kubectl delete pv
kubectl get pvc -A | grep -E 'confluent-permata|monitoring' || echo "PVC-BERSIH"
# ekspektasi: PVC-BERSIH
```

```bash
kubectl get nodes -o custom-columns=NAME:.metadata.name,CPU:.status.allocatable.cpu,MEM:.status.allocatable.memory
# ekspektasi: kapasitas cukup untuk 3 broker Kafka, SR, Connect, ksqlDB, C3, Prometheus, Grafana
```

# Section 2 Traefik Dev

Referensi:
- https://doc.traefik.io/traefik/routing/providers/kubernetes-crd/
- https://doc.traefik.io/traefik/middlewares/http/basicauth/
- https://kubernetes.io/docs/concepts/services-networking/service/#external-ips

## 2.1 Jalankan job APPLY

1. Buka job `traefik-dev-deploy`.
2. Klik **Build with Parameters**, isi `TRAEFIK_CONFIRM` = `APPLY`.
3. Klik **Build**.
4. Klik **Console Output**, cek baris `VIP menjawab HTTP`.

Ekspektasi:

- Job `Success`.
- Secret `traefik-tls`, `traefik-dashboard-auth`, dan `confluent-registry` dibuat di `traefik-dev`. Salinan `traefik-tls` dibuat di `jenkins` untuk route Jenkins.
- Deployment Traefik Ready dengan externalIPs `192.168.0.81`.
- Mode lab membuat sertifikat di `${WORKSPACE}/certs` milik job. Mode external memakai `certs/` hasil PKI yang tersinkron lewat repo.
- Console job memuat secret `traefik-tls` di `traefik-dev` dan `jenkins`, serta externalIPs `192.168.0.81`; tidak ada langkah manual.

# Section 3 Confluent for Kubernetes

Referensi:
- https://docs.confluent.io/operator/3.3/co-deploy-cfk.html
- https://docs.confluent.io/operator/3.3/co-custom-registry.html
- https://github.com/helm/helm/releases/tag/v3.22.1

## 3.1 Jalankan job PLAN

1. Buka job `confluent-dev-deploy`.
2. Klik **Build with Parameters**.
3. Isi `DEPLOY_CONFIRM` = `PLAN`.
4. Pastikan `PROJECT_DIR` = `/opt/confluent-permata` dan `SECRETS_ID` = `dev-secrets-env`.
5. Klik **Build**.
6. Klik **Console Output**.

Ekspektasi:

- Job `Success`.
- Console memuat pracheck REPORT, verifikasi Secret TLS yang disiapkan platform, render CRD, dan status CRD operator.
- Mode PLAN tidak membuat namespace, secret, atau install operator.

# Section 4 Deploy Confluent

Referensi:
- https://docs.confluent.io/operator/3.3/co-deploy-kafka.html
- https://docs.confluent.io/operator/3.3/co-kraft.html
- https://docs.confluent.io/operator/3.3/co-rbac.html

## 4.1 Apply lewat Jenkins

- BEFORE: CRD belum diterapkan, namespace confluent-dev hanya berisi operator.
- ACTION: render CRD, jalankan checklist REPORT, lalu deploy job dengan APPLY.

1. Buka job `confluent-dev-deploy`.
2. Klik **Build with Parameters**, isi `DEPLOY_CONFIRM` = `APPLY`.
3. Pastikan `SECRETS_ID` = `dev-secrets-env`.
4. Klik **Build**, tunggu status `Success`.

- Ganti `STORAGE_CLASS` sebelum APPLY pertama. PVC tidak berpindah StorageClass setelah ter-deploy; kalau salah, teardown dulu.

Ekspektasi:

- Console memuat apply Kafka, KRaft, Schema Registry, Connect, ksqlDB, Control Center.
- Credential, mds-token, dan pull secret dibuat pipeline. Secret TLS komponen disiapkan platform sejak 0.1.
- SR, Connect, dan ksqlDB butuh rolebinding ke cluster id masing-masing, bukan hanya SystemAdmin Kafka; tanpa itu komponen 401 TopicAuthorizationException.
- `ResourceOwner` dan `Developer*` wajib punya resourcePatterns; `SecurityAdmin` cluster-level; `KAFKA_CLUSTER_ID` diisi dari status Kafka saat apply.
- Plugin Connect diunduh init container dari Nexus raw-hosted anonim; checksum SHA512 wajib cocok dengan aset.
- Startup probe Connect 20 menit karena HDD; anti-affinity Connect `preferred`, bukan `required`, karena pool hanya satu node.
- Listener controller KRaft memakai `FileLoginModule` (workaround CFK); principal broker masuk init cluster admin agar auth-reader membaca `_confluent-metadata-auth`.
- local-path tidak mereplikasi blok: min ISR menjaga replika; REST MDS tertanam di broker port 8090.
- Tidak ada tercetak di console.

## 4.2 Gate CR ready

1. Buka build terakhir job `confluent-dev-deploy`.
2. Buka **Console Output**, cek baris `CR-READY-OK`.

Ekspektasi:

- Baris `CR-READY-OK: lima CR cluster-ready` dengan jumlah rolebinding CREATED minimal 4.
- Console memuat `kubectl get pods` dengan setiap pod READY seperti `1/1` dan STATUS Running, sesuai doc deploy Confluent Platform.
- Tidak ada langkah manual di workstation.

## 4.3 Routing

1. Buka **Console Output** build terakhir, cari baris apply `traefik-routes.yaml` dan `bootstrap-service.yaml`.

Ekspektasi:

- Route Kafka TCP dan HTTP Control Center diterapkan ke namespace `confluent-dev`.
- Route memakai secret `traefik-tls` yang dibuat job `traefik-dev-deploy`.

# Section 5 Monitoring Dev

Referensi:
- https://docs.confluent.io/operator/3.3/co-monitoring.html
- https://github.com/confluentinc/jmx-monitoring-stacks/tree/main/jmxexporter-prometheus-grafana/cfk

## 5.1 Jalankan job monitoring

1. Buka job `confluent-dev-monitoring-deploy`.
2. Klik **Build with Parameters**, isi `MONITORING_CONFIRM` = `APPLY`.
3. Klik **Build**, tunggu status `Success`.
4. Buka **Console Output**, cek baris `prometheus-server` dan `grafana` Ready.

Ekspektasi:

- Mode lab membuat sertifikat wildcard di `${WORKSPACE}/certs`. Mode external memverifikasi Secret TLS platform lewat `verify-pki.sh monitoring-only`.
- Namespace `monitoring-dev` berisi Prometheus dan Grafana.
- Tab Clients Control Center terisi setelah telemetri broker aktif.
- Secret `grafana-admin` dan `confluent-registry` dibuat pipeline. Secret `traefik-tls` dibuat pipeline dari sertifikat platform di `certs/`, atau dilewati bila sudah ada.
- Route `grafana-http` memakai `grafana.confluent-dev.playground.id`.
- Verifikasi deployment, PVC Bound, dan route dilakukan stage job, dibaca dari console.

# Section 6 Validasi

Referensi:
- https://docs.confluent.io/platform/8.3/

## 6.1 Jalankan functional testing

1. Buka job `confluent-dev-functional-testing`.
2. Klik **Build with Parameters**, isi `FUNCTIONAL_CONFIRM` = `RUN`.
3. Klik **Build**, buka **Console Output**.
4. Cek baris `PASS=<JUMLAH> FAIL=0 (suite_rc=0)`.
5. Cek baris `RBAC rolebinding CREATED`.
6. Cek baris `STATUS-RESOURCE-OK`.

Ekspektasi:

- `FAIL=0` dan status build `Success`.
- Semua CR cluster-ready, semua PVC Bound, Control Center menjawab HTTP.
- test-client memakai mTLS ke SR, Connect, dan ksqlDB; identitas client adalah sertifikat Control Center yang sudah punya rolebinding.
- Cakupan sesuai pengujian fungsional: semua komponen Confluent, RBAC, dan connector.

# Section 7 Teardown Dev

Referensi:
- https://docs.confluent.io/operator/3.3/co-delete-deployment.html
- https://kubernetes.io/docs/concepts/overview/working-with-objects/namespaces/

## 7.1 Teardown Confluent

1. Buka job `confluent-dev-teardown`.
2. Klik **Build with Parameters**, isi `TEARDOWN_CONFIRM` = `DELETE`.
3. Klik **Build**, tunggu status `Success`.
4. Buka **Console Output**, cek baris `VERIFIKASI BERSIH`.

Ekspektasi:

- CR Confluent, PVC, dan PV di namespace dev tidak tersisa.
- Status build `Success`.

## 7.2 Teardown monitoring dev

1. Buka job `confluent-dev-monitoring-teardown`.
2. Klik **Build with Parameters**, isi `MONITORING_TEARDOWN_CONFIRM` = `DRY-RUN`, klik **Build**.
3. Cek baris `MODE DRY-RUN: tidak ada resource dihapus.`
4. Ulangi dengan `MONITORING_TEARDOWN_CONFIRM` = `DELETE`.
5. Cek baris `VERIFIKASI TEARDOWN MONITORING DEV SELESAI.`

Ekspektasi:

- Namespace `monitoring-dev` hilang beserta Prometheus dan Grafana.
- Namespace `confluent-dev` sudah hilang oleh job `confluent-dev-teardown`.
## 7.3 Teardown Traefik dev

1. Buka job `traefik-dev-teardown`.
2. Klik **Build with Parameters**, isi `TRAEFIK_TEARDOWN_CONFIRM` = `DRY-RUN`, biarkan `TEARDOWN_NS` kosong, klik **Build**.
3. Cek baris `MODE DRY-RUN: tidak ada resource dihapus. Target namespace traefik-dev.`
4. Ulangi dengan `TRAEFIK_TEARDOWN_CONFIRM` = `DELETE`, biarkan `TEARDOWN_NS` kosong.
5. Cek baris `VERIFIKASI TEARDOWN TRAEFIK DEV SELESAI.`

Ekspektasi:

- Namespace `traefik-dev` hilang.
- Traefik lab tetap ada.

Langkah:

1. Alternatif manual hanya untuk lab yang punya akses terminal.

```bash
cd /home/cflt_adm/projects/confluent-permata/dev
for R in $(./assets/tools/helm3/helm list -n traefik-dev -q 2>/dev/null); do
  ./assets/tools/helm3/helm uninstall "$R" -n traefik-dev
done
kubectl delete namespace traefik-dev --ignore-not-found --timeout=600s
# ekspektasi: namespace traefik-dev hilang, Traefik lab tetap ada
```
