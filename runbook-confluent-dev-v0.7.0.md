# Runbook Confluent Dev: v0.6.0

# Section 0 Persiapan

Referensi:
- https://docs.confluent.io/operator/3.3/co-supported-environments.html
- https://www.jenkins.io/doc/pipeline/steps/kubernetes/

## 0.0 Prasyarat platform

- Disediakan tim platform sebelum operator mulai: Kubernetes, Jenkins, Nexus, StorageClass, dan Traefik platform di namespace `traefik` yang melayani Jenkins. Traefik platform bukan milik pipeline dev.
- Container image disimpan di Nexus. GitHub hanya menyimpan Dockerfile dan README.

Ekspektasi:
- Cluster, Jenkins, Nexus, dan StorageClass tersedia; Traefik platform di `traefik` melayani Jenkins.

## 0.1 Sertifikat PKI

- Ajukan CSR, terima tiga file: `fullchain.pem`, `cacerts.pem`, `privkey.pem`.
- Satu sertifikat dipakai semua komponen. Delapan nama Secret komponen berbeda karena tiap CR merujuk nama berbeda.

Langkah:

1. Mode PKI eksternal adalah satu-satunya mode.
2. Jalankan `create-csr.sh`.
3. Kirim `certs/<DOMAIN>.csr` ke PKI.
4. Terima tiga file dan simpan sebagai Jenkins Secret file credential: `dev-pki-fullchain`, `dev-pki-privkey`, `dev-pki-cacerts`.
5. Jangan commit tiga file itu. Root CA private key juga tidak pernah masuk repo, Jenkins, atau cluster. Untuk pemakaian manual, salin ke `certs/`; direktori itu di-ignore Git.

```bash
cd /home/cflt_adm/projects/confluent-permata/dev
ENVFILE=env/.env.dev.template bash scripts/create-csr.sh
openssl req -in certs/epslog.playground.id.csr -noout -subject -text | grep -A6 "Subject Alternative Name"
# ekspektasi: CSR-SIAP, CN=cp-k8s-01.playground.id, 23 DNS SAN termasuk *.epslog.playground.id dan *.kafka.epslog.svc.cluster.local, 5 IP SAN
```

Langkah:

1. Validasi rantai dan kecocokan kunci.
2. Buat Secret lewat `create-secrets.sh`.
3. Jalankan verifikasi.

```bash
cd /home/cflt_adm/projects/confluent-permata/dev
# Hanya untuk salinan manual di certs/; pipeline memakai path credential.
openssl verify -CAfile certs/cacerts.pem certs/fullchain.pem
openssl x509 -in certs/fullchain.pem -noout -modulus | openssl sha256
openssl rsa -in certs/privkey.pem -noout -modulus | openssl sha256
# ekspektasi: verify OK dan dua modulus sama
```

```bash
cd /home/cflt_adm/projects/confluent-permata/dev
ENVFILE=env/.env.dev.template bash scripts/create-secrets.sh
ENVFILE=env/.env.dev.template bash scripts/verify-pki.sh
# ekspektasi: PKI-OK untuk setiap komponen dan PKI-VERIFY-SELESAI
```

Ekspektasi:
- `kafka-tls`, `kraftcontroller-tls`, `schemaregistry-tls`, `connect-tls`, `ksqldb-tls`, `controlcenter-tls`, `prometheus-tls`, `alertmanager-tls`, `rootca`, dan `traefik-tls` dibuat `create-secrets.sh` dari path credential PKI; `traefik-tls` di `traefik-dev`, `confluent-dev`, dan `monitoring-dev`; Prometheus dan Alertmanager tanpa mTLS; tidak ada root CA private key di repo, Jenkins, atau cluster.

Referensi:
- https://docs.confluent.io/operator/3.3/co-manage-certificates.html
- https://github.com/confluentinc/confluent-kubernetes-examples/tree/master/security/production-secure-deploy

## 0.2 Tool agent (Jalur B, tanpa image kustom)

- Image agent standar `jenkins/inbound-agent:3385.vf1123fb_515da_-1` dipakai langsung; tidak ada build image.
- Tool statis (`kubectl`, `jq`, `envsubst`, `libjq.so.1`, `libonig.so.5`) disajikan Nexus raw-hosted `tools/` dan distage setiap job ke PVC `assets/tools/`. Checksum di-pin di `assets/tools.sha256`; unduhan diverifikasi sebelum dipakai.
- Binary Helm dan chart Traefik diverifikasi terhadap `assets/helm3.sha256` dan `assets/charts.sha256` sebelum dipakai. Hash Helm harus sama dengan rilis resmi v3.18.4 yang ada di PVC.
- Opsi lab alternatif: image cflt-tools dari `assets/images/jenkins-agent/Dockerfile` di repo dev.

Langkah:

1. Pastikan base image `jenkins/inbound-agent:3385.vf1123fb_515da_-1` ada di Nexus docker-hosted.
2. Pastikan lima berkas tool tersaji di raw-hosted `tools/`.

```bash
cd /home/cflt_adm/projects/confluent-permata/dev
curl -sk -o /dev/null -w "%{http_code}\n" "${NEXUS_URL:-http://lb-svr.playground.id:8081}/repository/raw-hosted/tools/kubectl"
# ekspektasi: 200
```

```bash
cd /home/cflt_adm/projects/confluent-permata/dev
skopeo inspect --tls-verify=false docker://lb-svr.playground.id:8082/jenkins/inbound-agent:3385.vf1123fb_515da_-1 | grep -E '"Name"|"Digest"'
# ekspektasi: Name memuat inbound-agent, Digest terisi
```

## 0.3 Pod template

Langkah:

1. Buka **Manage Jenkins > Clouds**.
2. Pada cloud Kubernetes, klik **Pod Templates**.
3. Buka template dengan label `cflt-agent`.
4. Isi **Docker Image** dengan `lb-svr.playground.id:8082/jenkins/inbound-agent:3385.vf1123fb_515da_-1`.
5. Pastikan **Service Account** `jenkins`, volume PVC `confluent-project` pada `/opt/confluent-permata`, dan nodeSelector `cp-k8s-05.playground.id` tidak berubah.
6. Klik **Save**.
7. Bila Jenkins baru belum punya template, klik **Add Pod Template**, isi nama dan label `cflt-agent`, lalu field yang sama seperti langkah 4 dan 5.

Ekspektasi:
- Log job berikutnya menampilkan `image: "lb-svr.playground.id:8082/jenkins/inbound-agent:3385.vf1123fb_515da_-1"`.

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
- Credential `github-cfk-jenkins-pat` tampil di daftar; PAT hanya membaca repo; tanggal kedaluwarsa dicatat untuk rotasi.

Referensi:
- https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/managing-your-personal-access-tokens
- https://docs.github.com/en/rest/authentication/permissions-required-for-fine-grained-personal-access-tokens?apiVersion=2026-03-10

## 0.6 Nilai environment dev lewat GitHub

1. Buka `https://github.com/risangadlih/cfk-jenkins`, branch `dev`.
2. Buka file `env/.env.dev.template`, klik ikon **pencil**.
3. Ganti nilai: `NAMESPACE`, `DOMAIN`, `INGRESS_VIP`, `TRAEFIK_NAMESPACE`, `MONITORING_NAMESPACE`, `STORAGE_CLASS`, `REGISTRY`, `REGISTRY_USER`, versi, dan nama node.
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

## 0.7b Credential PKI

- Tiga file PKI disimpan sebagai **Secret file**, bukan di repo. Ulangi langkah 2 sampai 7 di 0.7 untuk setiap file.

| File | ID credential |
|------|---------------|
| `fullchain.pem` | `dev-pki-fullchain` |
| `privkey.pem` | `dev-pki-privkey` |
| `cacerts.pem` | `dev-pki-cacerts` |

- Pipeline mengekspornya sebagai `CERT_FULLCHAIN`, `CERT_PRIVKEY`, dan `CERT_CACERTS`. ID bisa diganti dengan env `PKI_FULLCHAIN_ID`, `PKI_PRIVKEY_ID`, dan `PKI_CACERTS_ID`.

Referensi:
- https://www.jenkins.io/doc/book/security/credentials/
- https://plugins.jenkins.io/credentials/

## 0.8 Buat 9 job dev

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
| `confluent-dev-rbac` | `jenkins/Jenkinsfile-confluent-dev-rbac` | `RBAC_CONFIRM` | `DRY-RUN`, `APPLY`, `DELETE` |
| `confluent-dev-teardown` | `jenkins/Jenkinsfile-confluent-dev-teardown` | `TEARDOWN_CONFIRM` | `DRY-RUN`, `DELETE` |
| `confluent-dev-functional-testing` | `jenkins/Jenkinsfile-confluent-dev-functional-testing` | `FUNCTIONAL_CONFIRM` | `DRY-RUN`, `RUN`, `DELETE` |
| `confluent-pre-deployment-checklist` | `jenkins/Jenkinsfile-confluent-pre-deployment-checklist` | `CHECK_MODE` | `REPORT`, `STRICT` |
| `confluent-dev-monitoring-deploy` | `jenkins/Jenkinsfile-confluent-dev-monitoring-deploy` | `MONITORING_CONFIRM` | `PLAN`, `APPLY` |
| `confluent-dev-monitoring-teardown` | `jenkins/Jenkinsfile-confluent-dev-monitoring-teardown` | `MONITORING_TEARDOWN_CONFIRM` | `DRY-RUN`, `DELETE` |

Ekspektasi:
- Checkout memakai HTTPS dan PAT; file repo dari checkout job; aset biner dan tool statis dari `${PROJECT_DIR}/assets`.

## 0.9 Verifikasi sembilan job dev

1. Buka dashboard Jenkins.
2. Pastikan sembilan job dev tampil dengan nama sesuai tabel 0.8.
3. Buka tiap job, pastikan parameter String `SECRETS_ID` dan `PROJECT_DIR`, parameter Choice sesuai tabel. `traefik-dev-deploy` punya dua Choice: `TRAEFIK_CONFIRM` dan `K8S_MATRIX`.

Ekspektasi:
- Sembilan job tampil dan parameter sesuai.

## 0.10 Job pertama: preflight

1. Buka job `traefik-dev-deploy`.
2. Klik **Build with Parameters**.
3. Isi `TRAEFIK_CONFIRM` = `PLAN` dan `K8S_MATRIX` = `ALLOW-LAB` untuk lab, `STRICT` untuk permata.
4. Pastikan `PROJECT_DIR` = `/opt/confluent-permata` dan `SECRETS_ID` = `dev-secrets-env`.
5. Klik **Build**.
6. Klik **Console Output**, cek baris `Checkout`.
7. Cek baris `Envfile dirakit: 62 variabel`. Bila muncul `GAGAL: credential dev-secrets-env berisi N baris`, upload ulang file 13 baris di 0.7.
8. Cek baris `MATRIX-OK` atau `PERINGATAN` untuk versi Kubernetes.
9. Cek baris `PRE-FLIGHT OK`.
10. Pastikan baris itu memuat namespace `epslog`.

Ekspektasi:
- Job `Success`; `PRE-FLIGHT OK` memuat versi Kubernetes, lima node Ready, Helm 3.x, image agent standar, image Traefik dari Nexus, RBAC ServiceAccount, dan namespace `epslog`; lab memakai `K8S_MATRIX` = `ALLOW-LAB`, permata wajib `STRICT` dengan Kubernetes 1.31; tanpa perintah terminal.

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
- Namespace confluent-permata hilang; Jenkins masih bisa dibuka di `https://jenkins.permata.playground.id`.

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
- Job `Success`; Secret `traefik-tls`, `traefik-dashboard-auth`, `local-registry` di `traefik-dev`; Deployment Traefik Ready dengan externalIPs `192.168.0.81`, provider `kubernetesCRD.namespaces` hanya `traefik-dev`, `epslog`, `monitoring-dev`; wildcard diambil dari credential `dev-pki-fullchain` dan `dev-pki-privkey`; stage `Tools` mencetak `TOOLS-OK`. Pipeline dev tidak membuat atau mengubah apa pun di namespace `traefik`, `jenkins`, atau route Jenkins.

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
- Job `Success`; console memuat verifikasi Secret TLS, render CRD, dan status CRD operator; PLAN tidak membuat secret dan tidak install operator. Pemeriksaan S0 sampai S8 dijalankan lewat job `confluent-pre-deployment-checklist`, bukan di job ini.

# Section 4 Deploy Confluent

Referensi:
- https://docs.confluent.io/operator/3.3/co-deploy-kafka.html
- https://docs.confluent.io/operator/3.3/co-kraft.html
- https://docs.confluent.io/operator/3.3/co-rbac.html

## 4.1 Apply lewat Jenkins

1. Buka job `confluent-dev-deploy`.
2. Klik **Build with Parameters**, isi `DEPLOY_CONFIRM` = `APPLY`.
3. Pastikan `SECRETS_ID` = `dev-secrets-env`.
4. Klik **Build**, tunggu status `Success`.

- Pastikan job `traefik-dev-deploy` sudah `Success` (APPLY); `Pre-flight` job deploy gagal bila deployment `traefik` tidak ada di `TRAEFIK_NAMESPACE`.
- Ganti `STORAGE_CLASS` sebelum APPLY pertama. PVC tidak berpindah StorageClass setelah ter-deploy; kalau salah, teardown dulu.

Ekspektasi:
- Console memuat `ASSETS-OK`, `Pre-flight OK`, `PKI-OK` untuk 8 secret komponen, `CERTS-DEPLOY-OK` setelah Secret lengkap, apply Kafka, KRaft, Schema Registry, Connect, ksqlDB, Control Center, lalu `CR-READY-OK`; Secret TLS, credential, mds-token, dan pull secret dibuat pipeline dari credential PKI; `KAFKA_CLUSTER_ID` diisi dari status Kafka saat apply; plugin Connect diunduh dari Nexus dengan checksum SHA512; tanpa kredensial tercetak di console. Rolebinding dan uji C3/functional dijalankan job `confluent-dev-rbac` dan `confluent-dev-functional-testing`, bukan di job ini.

## 4.2 Jalankan job RBAC

1. Buka job `confluent-dev-rbac`.
2. Klik **Build with Parameters**, isi `RBAC_CONFIRM` = `DRY-RUN`, klik **Build**.
3. Cek baris `MODE DRY-RUN: KafkaRestClass dan rolebinding lolos validasi sisi server`.
4. Ulangi dengan `RBAC_CONFIRM` = `APPLY`.
5. Cek baris `RBAC OK: 15 rolebinding terkelola CREATED`.
6. Ulangi dengan `RBAC_CONFIRM` = `DELETE` untuk mencabut 21 binding terkelola; cek baris `RBAC DELETE OK: 21 binding terkelola dihapus, 9 internal-* dan 0 ftest tetap`. DELETE menolak jalan bila binding `-ftest-` masih ada.
7. Setelah `DELETE`, jalankan `RBAC_CONFIRM` = `APPLY` lagi sebelum job lain butuh binding. Binding uji fungsional (`-ftest-`) tidak dibuat job ini; job `confluent-dev-functional-testing` mode `RUN` yang membuatnya.

Ekspektasi:
- Mode `DRY-RUN`: validasi server `KafkaRestClass` dan rolebinding; tidak ada resource diubah.
- Mode `APPLY`: `KAFKA_CLUSTER_ID` tercetak; 21 binding template CREATED; total 30 binding dengan 9 `internal-*`. Binding SystemAdmin `svc-cflt-sr`, `svc-cflt-connect`, dan `svc-cflt-ksql` dibatasi ke cluster komponennya, bukan global. Enam binding `suite-*` memberi izin cleanup ftest yang sempit.
- Mode `DELETE`: 21 binding terkelola dihapus; 9 binding `internal-*`, binding `ftest`, dan `KafkaRestClass default` tetap. Job menolak DELETE bila binding `-ftest-` masih ada; jalankan functional DELETE dulu.

## 4.3 Gate CR ready

1. Buka build terakhir job `confluent-dev-deploy`.
2. Buka **Console Output**, cek baris `CR-READY-OK`.

Ekspektasi:
- Baris `CR-READY-OK: lima CR cluster-ready, semua pod READY dan Running`.

## 4.4 Routing

1. Buka **Console Output** build terakhir, cari baris apply `traefik-routes.yaml` dan `bootstrap-service.yaml`.

Ekspektasi:
- Route Kafka TCP dan HTTP Control Center diterapkan ke `epslog` memakai secret `traefik-tls`.

# Section 5 Monitoring Dev

Referensi:
- https://docs.confluent.io/operator/3.3/co-monitoring.html
- https://github.com/confluentinc/jmx-monitoring-stacks/tree/main/jmxexporter-prometheus-grafana/cfk

## 5.1 Jalankan job monitoring

1. Buka job `confluent-dev-monitoring-deploy`.
2. Klik **Build with Parameters**, isi `MONITORING_CONFIRM` = `APPLY`.
3. Klik **Build**, tunggu status `Success`.
4. Buka **Console Output**, cek baris `CERTS-OK`, `prometheus-server`, dan `grafana` Ready.

Ekspektasi:
- Job `Success`; Secret `traefik-tls` disinkronkan di `monitoring-dev` dari credential PKI, `grafana-admin` dan `local-registry` dibuat pipeline; namespace `monitoring-dev` berisi Prometheus dan Grafana; route `grafana-http` di `monitoring-dev` memakai `grafana.epslog.playground.id` dan dilayani Traefik di `traefik-dev` karena providernya memantau `monitoring-dev`.

# Section 6 Validasi

Referensi:
- https://docs.confluent.io/platform/8.3/

## 6.1 Jalankan functional testing

1. Buka job `confluent-dev-functional-testing`.
2. Klik **Build with Parameters**, isi `FUNCTIONAL_CONFIRM` = `DRY-RUN` (default), klik **Build**.
3. Cek baris `Pre-flight DRY-RUN OK`, `MODE DRY-RUN: functional suite dilewati`, dan `STATUS-RESOURCE-OK`; pod `test-client` tidak dibuat dan suite tidak dijalankan.
4. Ulangi dengan `FUNCTIONAL_CONFIRM` = `RUN`; job membuat 10 rolebinding ftest sebelum suite.
5. Klik **Build**, buka **Console Output**.
6. Cek baris `RBAC FTEST OK: 10 rolebinding ftest CREATED`.
7. Cek baris `PASS=<JUMLAH> FAIL=0 (suite_rc=0)`.
8. Cek baris `RBAC rolebinding CREATED`.
9. Cek baris `STATUS-RESOURCE-OK`.
10. Untuk membersihkan artifak uji, ulangi dengan `FUNCTIONAL_CONFIRM` = `DELETE`; cek baris `MODE DELETE: binding cleanup RBAC siap`, `FUNCTIONAL RBAC DELETE OK: 10 ftest dihapus` dan `FUNCTIONAL DELETE OK: connector, stream/topik, subject, pod test-client, dan rolebinding ftest bersih.` Bila salah satu binding `suite-*` bukan `CREATED`, job berhenti dengan pesan `jalankan confluent-dev-rbac mode APPLY dulu`; jalankan job RBAC mode `APPLY` lalu ulangi.
11. Setelah `DELETE`, pod `test-client`, connector `ftest-datagen`, stream `FTEST_ORDERS`/topik `ftest-orders`, subject `ftest-value`, dan 10 rolebinding `ftest` tidak ada. Binding `internal-*` tidak disentuh.
12. Urutan yang disarankan: `RBAC APPLY` -> functional `RUN` -> functional `DELETE`. `RBAC DELETE` dipakai terpisah bila ingin mencabut semua binding non-internal.

Ekspektasi:
- `DRY-RUN`: hanya cek read-only (`URL UI`, `RBAC dan C3`, `Status resource`) dan validasi server manifest `test-client` serta 10 rolebinding ftest; tidak membuat pod, tidak apply, tidak port-forward, tidak exec, tidak menjalankan `run-functional-test.sh`.
- `RUN`: 10 rolebinding ftest CREATED, `FAIL=0`, dan status build `Success`; semua CR cluster-ready, semua PVC Bound, Control Center menjawab HTTP; test-client memakai mTLS ke SR, Connect, dan ksqlDB dengan identitas sertifikat Control Center.
- `DELETE`: cleanup artifak suite fungsional. Script membuat `test-client` sementara bila pod belum ada, menjalankan `tests/delete-functional-test.sh` in-pod, menghapus `/tmp/cli.properties` di `ksqldb-0`, menghapus pod `test-client`, lalu menghapus 10 rolebinding ftest. Stage URL/C3/status dilewati. Bila `DROP STREAM ... DELETE TOPIC` gagal karena timeout controller KRaft, script mengulang sampai 4 percobaan sebelum menyatakan gagal. Build `Success` hanya bila connector, stream/topik, subject, pod, dan rolebinding ftest terverifikasi hilang.
- Hapus subject SR `ftest-value` wajib dua langkah: soft delete (`DELETE /subjects/ftest-value`) lalu permanent (`?permanent=true`); butuh role `ResourceOwner` pada Subject `ftest` (`sr-ftest-resourceowner-subject`), karena `DeveloperManage` tidak punya izin Delete.

# Section 7 Teardown Dev

Referensi:
- https://docs.confluent.io/operator/3.3/co-delete-deployment.html
- https://kubernetes.io/docs/concepts/overview/working-with-objects/namespaces/

## 7.1 Teardown Confluent

1. Buka job `confluent-dev-teardown`.
2. Klik **Build with Parameters**, isi `TEARDOWN_CONFIRM` = `DRY-RUN`, klik **Build**.
3. Cek baris `MODE DRY-RUN: tidak ada resource dihapus.`
4. Ulangi dengan `TEARDOWN_CONFIRM` = `DELETE`, klik **Build**, tunggu status `Success`.
5. Buka **Console Output**, cek urutan Section 2a sampai 10.

Ekspektasi:
- Section 2a menghapus application resources sesuai doc `co-delete-deployment` (ClusterLink, ConfluentRolebinding, Connector, KafkaTopic, SchemaExporter, Schema, KafkaRestClass, USMAgent), lalu Section 2b komponen, Kafka, dan KRaftController.
- Section 3 mencetak `Namespace clean: tidak ada resource Confluent tersisa`; bila ada sisa, build gagal dan mencetak daftar resource untuk patch finalizer manual (Opsi A).
- Section 5 mencetak `Operator CFK dihapus`; Section 7 mencetak `Namespace <ns> sudah hilang`.
- Section 10 mencetak `VERIFIKASI BERSIH: namespace, PVC, dan PV tidak tersisa` dan `Namespace <ns> masih ada: TIDAK`.
- Gate Section 10 gagal bila kubectl tidak berfungsi; tidak pernah mencetak `VERIFIKASI BERSIH` tanpa bukti `NotFound`.

## 7.2 Teardown monitoring dev

1. Buka job `confluent-dev-monitoring-teardown`.
2. Klik **Build with Parameters**, isi `MONITORING_TEARDOWN_CONFIRM` = `DRY-RUN`, klik **Build**.
3. Cek baris `MODE DRY-RUN: tidak ada resource dihapus.`
4. Ulangi dengan `MONITORING_TEARDOWN_CONFIRM` = `DELETE`.
5. Cek baris `VERIFIKASI TEARDOWN MONITORING DEV SELESAI.`

Ekspektasi:
- Namespace `monitoring-dev` hilang beserta Prometheus dan Grafana.

## 7.3 Teardown Traefik dev

1. Buka job `traefik-dev-teardown`.
2. Klik **Build with Parameters**, isi `TRAEFIK_TEARDOWN_CONFIRM` = `DRY-RUN`, klik **Build**.
3. Cek baris `MODE DRY-RUN: tidak ada resource dihapus. Target namespace traefik-dev.`
4. Ulangi dengan `TRAEFIK_TEARDOWN_CONFIRM` = `DELETE`.
5. Cek baris `VERIFIKASI TEARDOWN TRAEFIK DEV SELESAI: namespace traefik-dev hilang` dan `PV-DEV-BERSIH`.

Ekspektasi:
- Namespace target hilang; Traefik platform di `traefik` tetap ada.
- Target tetap `traefik-dev`. Job menolak `TEARDOWN_NS` dan namespace lain. Hanya release `traefik` yang di-uninstall.
- Mode DELETE menolak berjalan bila `epslog` atau `monitoring-dev` masih berisi IngressRoute atau IngressRouteTCP.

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
