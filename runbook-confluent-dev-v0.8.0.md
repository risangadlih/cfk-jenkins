# Runbook Confluent Dev: v0.8.0

# Section 0 Persiapan

Referensi:
- https://docs.confluent.io/operator/3.3/co-supported-environments.html
- https://www.jenkins.io/doc/pipeline/steps/kubernetes/

## 0.0 Prasyarat platform

- Kubernetes, Jenkins, Nexus, StorageClass, dan Traefik platform di namespace `traefik` sudah tersedia.
- Traefik platform melayani Jenkins. Traefik dev dipasang di namespace `epslog`, sama dengan namespace Confluent dev.
- Image disimpan di Nexus. Repo GitLab hanya menyimpan pipeline, script, manifest, dan checksum.

Ekspektasi:
- Cluster, Jenkins, Nexus, StorageClass, dan Traefik platform siap dipakai.

## 0.1 Sertifikat PKI

- Tim platform/PKI membuat keypair, CSR, dan sertifikat dengan CN `cp-k8s-01.playground.id` serta SAN 23 DNS dan 5 IP.
- Operator menerima tiga file: `fullchain.pem`, `cacerts.pem`, dan `privkey.pem`.
- `fullchain.pem` berisi sertifikat server lalu sertifikat intermediate CA. File ini dipakai sebagai sertifikat TLS server.
- `cacerts.pem` berisi sertifikat root CA, dan intermediate CA bila perlu, untuk memverifikasi penerbit sertifikat. File ini tidak berisi private key.
- `privkey.pem` adalah private key pasangan `fullchain.pem`. File ini dibuat bersama CSR dan tidak dikirim ke PKI.
- Satu sertifikat dipakai semua komponen. Delapan nama Secret komponen berbeda karena tiap CR merujuk nama berbeda.

Langkah:

1. Buka Jenkins, klik **Manage Jenkins > Credentials > System > Global**.
2. Klik **Add Credentials**.
3. Pada **Kind**, pilih **Secret file**, klik **Next**.
4. Pada **File**, unggah `fullchain.pem`.
5. Isi **ID** `dev-pki-fullchain`.
6. Isi **Description** `Sertifikat PKI fullchain Confluent dev`.
7. Klik **Create**.
8. Ulangi langkah 2 sampai 7 untuk `privkey.pem` dengan ID `dev-pki-privkey` dan `cacerts.pem` dengan ID `dev-pki-cacerts`.

Ekspektasi:
- Credential `dev-pki-fullchain`, `dev-pki-privkey`, dan `dev-pki-cacerts` tampil di daftar Jenkins; private key tidak masuk Git, PVC, artefak build, atau console log.
- `create-secrets.sh` membuat Secret TLS dengan prefix `-tls` untuk delapan komponen, ditambah `rootca` dan `traefik-tls`.
- `traefik-tls` disalin ke namespace `epslog` dan `monitoring-dev`. Prometheus dan Alertmanager tidak memakai mTLS.
- Root CA private key tidak disimpan di repo, Jenkins, atau cluster.
- Job `confluent-pre-deployment-checklist` memeriksa rantai sertifikat dan masa berlaku.
- Job `confluent-dev-deploy` mode `APPLY` mencetak `PKI-OK` untuk setiap komponen dan `PKI-VERIFY-SELESAI`.

Referensi:
- https://docs.confluent.io/operator/3.3/co-manage-certificates.html
- https://github.com/confluentinc/confluent-kubernetes-examples/tree/master/security/production-secure-deploy

## 0.2 Tool agent Jalur B

- Image agent resmi `jenkins/inbound-agent:3398.v6017b_7079644-1-jdk21` dipakai langsung dari Nexus; tidak ada build image.
- Tool wajib: `kubectl` v1.31.4, `jq` 1.7.1 static, `envsubst` GNU gettext 0.23.1, dan Helm v3.18.4.
- Job bootstrap `dev-seed` (0.7d) mengunduh tool, chart, dan plugin connector dari URL resmi pinned, memverifikasi checksum, mengunggah ke Nexus REST, mengunduh ulang, lalu menyalin ke PVC `confluent-project`: `assets/tools/bin` (`kubectl`, `jq`, `envsubst`), `assets/tools/helm3/helm`, `assets/charts`, dan `assets/plugins`.
- Pipeline tidak mengunduh tool dari Nexus saat job berjalan. Setiap job memanggil `scripts/verify-pvc-tools.sh` untuk memastikan tool dan checksum cocok.
- Binary Helm dan chart Traefik diverifikasi terhadap `assets/helm3.sha256` dan `assets/charts.sha256`.

Ekspektasi:
- Repo Nexus `raw-hosted` dan `helm-hosted` ada, credential Jenkins `nexus-uploader` lolos gate awal, dan job `dev-seed` mencetak `TOOLS-OK` serta `SEED-VERIFY-OK`.
- PVC berisi tiga tool statis, Helm v3.18.4, empat chart, dan tujuh plugin connector.

Referensi:
- https://help.sonatype.com/en/components-api.html
- https://plugins.jenkins.io/credentials-binding/

## 0.2b Mirror image agent ke Nexus

- Sumber resmi: https://hub.docker.com/r/jenkins/inbound-agent
- Versi `3398.v6017b_7079644-1-jdk21` dipilih karena JDK 21 dan multi-arch. Tag versi dipakai agar reproducible.
- Tim platform memirror image resmi ke Nexus docker-hosted sebelum pod template `cflt-agent` dipakai. Operator tidak menjalankan perintah mirror.
- Jalur live memakai image resmi tanpa tool tambahan.

Ekspektasi:
- Image `lb-svr.playground.id:8082/jenkins/inbound-agent:3398.v6017b_7079644-1-jdk21` tersedia di Nexus docker-hosted.
- Jenkins dapat start agent `cflt-agent` dari image itu.

Referensi:
- https://hub.docker.com/r/jenkins/inbound-agent
- https://github.com/jenkinsci/docker-agent

## 0.3 Pod template

Langkah:

1. Buka **Manage Jenkins > Clouds**.
2. Pada cloud Kubernetes, klik **Pod Templates**.
3. Buka template dengan label `cflt-agent`.
4. Isi **Docker Image** dengan `lb-svr.playground.id:8082/jenkins/inbound-agent:3398.v6017b_7079644-1-jdk21`.
5. Pastikan cloud Kubernetes memakai namespace `jenkins`, **Service Account** `jenkins`, volume PVC `confluent-project` pada `/opt/confluent-permata`, dan nodeSelector `cp-k8s-01.playground.id` tidak berubah.
6. Klik **Save**.
7. Bila Jenkins baru belum punya template, klik **Add Pod Template**, isi nama dan label `cflt-agent`, lalu field yang sama seperti langkah 4 dan 5.

Ekspektasi:
- Log job berikutnya menampilkan `image: "lb-svr.playground.id:8082/jenkins/inbound-agent:3398.v6017b_7079644-1-jdk21"`.

Referensi:
- https://plugins.jenkins.io/kubernetes/

## 0.4 Repo GitLab

- Nilai yang belum tersedia di lingkungan ini memakai placeholder Section 0: `<GITLAB-URL>`, `<GITLAB-GROUP>`, `<GITLAB-PROJECT>`, `<GITLAB-SERVICE-ACCOUNT>`, dan `<NEXUS-UPLOAD-USER>`. `gitlab.playground.id` tidak resolve; hanya `gitlab.com` resolve. Ganti placeholder dengan host, group, dan project GitLab yang nyata sebelum menjalankan langkah.
- Root repo GitLab adalah isi direktori `dev/`. `jenkins/` tetap di root repo agar **Script Path** tetap `jenkins/Jenkinsfile-...`.
- Jangan menaruh binary tool, chart, atau zip plugin di GitLab. Binary dan chart masuk Nexus, lalu di-seed ke PVC oleh job `dev-seed`.

- Berkas yang diunggah ke GitLab:
- `jenkins/`
- `scripts/`
- `crds/`
- `values/`
- `env/.env.dev.template`
- `assets/*.sha256`
- `assets/images.txt`
- `assets/dashboards/`
- `assets/plugins/SHA256SUMS-connectors.txt`
- `.gitignore`

- Berkas yang tidak diunggah ke GitLab:
- `env/dev-secrets.env`
- `certs/`
- `assets/tools/`
- `assets/charts/*.tgz`
- `assets/plugins/*.zip`
- `work/`

Langkah:

1. Buat project GitLab di `https://gitlab.com/<GITLAB-GROUP>/<GITLAB-PROJECT>`.
2. Buat branch `dev` bila project belum memilikinya.
3. Dari direktori `dev/`, arahkan origin ke repo GitLab dan dorong branch `dev`.

```bash
cd /home/cflt_adm/projects/confluent-permata/dev
git remote add origin "https://gitlab.com/<GITLAB-GROUP>/<GITLAB-PROJECT>.git" 2>/dev/null || true
git remote set-url origin "https://gitlab.com/<GITLAB-GROUP>/<GITLAB-PROJECT>.git"
git status --short
git add -A
git commit -m "feat(dev): runbook dan aset environment dev" || echo "TIDAK-ADA-PERUBAHAN"
if [ "${OFFLINE:-0}" = "1" ]; then
  echo "MODE OFFLINE: fetch dan push GitLab dilewati; commit tersimpan lokal"
else
  git fetch origin
  git push -u origin dev
fi
# ekspektasi: branch dev terkirim ke GitLab, tanpa berkas di daftar larangan, atau MODE OFFLINE jika OFFLINE=1
```

```bash
if [ "${OFFLINE:-0}" = "1" ]; then
  echo "MODE OFFLINE: ls-remote dilewati"
else
  git ls-remote --heads origin | grep -c 'refs/heads/dev'
fi
# ekspektasi: 1, artinya branch dev ada di remote GitLab, atau MODE OFFLINE jika OFFLINE=1
```

Ekspektasi:
- Branch `dev` ada di GitLab; `jenkins/Jenkinsfile-...`, `scripts/`, `crds/`, `values/`, `env/.env.dev.template`, checksum, dashboard, dan checksum connector ada di root repo.
- `env/dev-secrets.env`, `certs/`, `assets/tools/`, chart `.tgz`, zip plugin, dan `work/` tidak ada di repo.

Referensi:
- https://docs.gitlab.com/user/project/repository/

## 0.5 Credential GitLab dan Nexus uploader

Langkah:

1. Login GitLab sebagai service account `<GITLAB-SERVICE-ACCOUNT>`.
2. Buka **Preferences > Access Tokens**.
3. Isi **Token name** `cfk-jenkins-dev-read`, **Expiration** 90 hari.
4. Pada **Select scopes**, centang **read_repository** saja.
5. Klik **Create personal access token**.
6. Salin nilai token ke tempat aman; token tidak bisa dilihat lagi.

Langkah:

1. Buka Jenkins, klik **Manage Jenkins > Credentials > System > Global**.
2. Klik **Add Credentials**.
3. Pada **Select a type of credential**, pilih **Username with password**, klik **Next**.
4. Pada **Scope**, pilih **Global**.
5. Isi **Username** `<GITLAB-SERVICE-ACCOUNT>`.
6. Isi **Password** dengan personal access token service account.
7. Isi **ID** `gitlab-cfk-read`.
8. Isi **Description** `Service account read_repository untuk checkout GitLab`.
9. Klik **Create**.

Langkah:

1. Pada halaman yang sama, klik **Add Credentials**.
2. Pilih **Username with password**, klik **Next**.
3. Isi **Username** `<NEXUS-UPLOAD-USER>` dan **Password** akun uploader Nexus yang boleh menulis ke `raw-hosted` dan `helm-hosted`.
4. Isi **ID** `nexus-uploader`.
5. Isi **Description** `Uploader dev-seed ke Nexus`.
6. Klik **Create**.

- Akun uploader Nexus adalah prasyarat platform. Akun wajib punya privilege `nx-component-upload`, `nx-repository-view-raw-hosted-*-edit`, `nx-repository-view-helm-hosted-*-edit`, ditambah `browse` dan `read` pada kedua repo hosted.

Ekspektasi:
- Credential `gitlab-cfk-read` dan `nexus-uploader` tampil di daftar; token GitLab hanya punya scope `read_repository`; tanggal kedaluwarsa token dicatat untuk rotasi.
- Akun uploader Nexus punya privilege tulis ke `raw-hosted` dan `helm-hosted`.

Referensi:
- https://docs.gitlab.com/user/profile/personal_access_tokens/
- https://www.jenkins.io/doc/book/using/using-credentials/
- https://help.sonatype.com/en/uploading-components.html

## 0.6 Nilai environment dev lewat GitLab

1. Buka `https://gitlab.com/<GITLAB-GROUP>/<GITLAB-PROJECT>`, branch `dev`.
2. Buka file `env/.env.dev.template`, klik ikon **pencil**.
3. Ganti nilai: `NAMESPACE`, `DOMAIN`, `INGRESS_VIP`, `TRAEFIK_NAMESPACE`, `MONITORING_NAMESPACE`, `STORAGE_CLASS`, `REGISTRY`, `REGISTRY_USER`, versi, dan nama node.
4. Baris tetap memakai placeholder. Nilainya diisi lewat credential `dev-secrets-env` pada 0.7.
5. Klik **Commit changes...**.
6. Di field **Commit message**, tulis pesan commit singkat.
7. Di bawah field, pilih radio **Commit directly to the dev branch**.
8. Klik **Commit changes**.
9. Cek daftar commit branch `dev`, commit baru tampil paling atas.

Ekspektasi:
- Commit tampil di branch `dev`. Job menolak envfile yang masih memuat placeholder `<...>`.

Referensi:
- https://docs.gitlab.com/user/project/repository/files/edit/

## 0.7 Credential dev-secrets-env

1. Buat file `dev-secrets.env`, isi 13 baris di bawah, ganti `<ISI-DI-SINI>` dengan nilai nyata. Untuk dev satu principal, semua baris password principal (`LDAP_SEARCH_PASSWORD`, `KAFKA_PASS`, `MDS_ADMIN_PASS`, `SR_CLIENT_PASS`, `CONNECT_CLIENT_PASS`, `KSQL_CLIENT_PASS`, `C3_CLIENT_PASS`) wajib sama dengan `NEXUS_PASS`, yaitu password akun `RBAC_PRINCIPAL`. `JENKINS_ADMIN_PASS`, `TRAEFIK_DASHBOARD_PASS`, dan `GRAFANA_ADMIN_PASS` tetap unik.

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

## 0.7c Satu principal dev

- Dev memakai `RBAC_PRINCIPAL=cflt_adm` untuk seluruh akses: admin, test client, rolebinding `ftest`, runtime SR/Connect/ksqlDB/C3, serta akun bootstrap Kafka, MDS, dan bind LDAP.
- `LDAP_SEARCH_USER` diisi `CN=cflt_adm,OU=Confluent,DC=playground,DC=id`. Akun ini harus bisa bind dan search ke LDAP.
- Semua variabel `*_USER` principal diturunkan dari `RBAC_PRINCIPAL` di `env/.env.dev.template`. Job functional memakai default `PLATFORM_ADMINS=cflt_adm`.
- Pola ini hanya untuk dev. Dev permata nanti memakai service account tunggal lewat `RBAC_PRINCIPAL` dan tidak memakai akun manusia `cflt_adm`.
- Password principal sama dengan `NEXUS_PASS` dan diisi lewat `dev-secrets-env`. `scripts/create-secrets.sh` mengizinkan password sama hanya untuk variabel milik principal tunggal.
- Untuk fresh install, tidak ada binding lama yang perlu dimigrasikan. Setelah Jenkins credential diunggah ulang, jalankan deploy dari nol lalu `RBAC_CONFIRM=APPLY`.

## 0.7d Job bootstrap dev-seed

- Job `dev-seed` terpisah dari sembilan job pipeline. Jalankan setelah image agent ada di Nexus, pod template `cflt-agent` siap, dan enam credential Jenkins tersedia: `dev-secrets-env`, `dev-pki-fullchain`, `dev-pki-privkey`, `dev-pki-cacerts`, `gitlab-cfk-read`, `nexus-uploader`.

1. Buka **Jenkins > New Item**, isi nama `dev-seed`, pilih **Pipeline**, klik **OK**.
2. Centang **This project is parameterized**, tambah String Parameter `SECRETS_ID` default `dev-secrets-env` dan `PROJECT_DIR` default `/opt/confluent-permata`.
3. Pada **Pipeline**, pilih **Pipeline script from SCM**, **SCM** = **Git**, **Repository URL** `https://gitlab.com/<GITLAB-GROUP>/<GITLAB-PROJECT>.git`.
4. Pilih **Credentials** `gitlab-cfk-read`, **Branch** `*/dev`, **Script Path** `jenkins/Jenkinsfile-dev-seed`, klik **Save**.
5. Klik **Build with Parameters**, klik **Build**, tunggu status `Success`.
6. Buka **Console Output**, cek baris `SEED-OK` untuk setiap tool, chart, dan plugin, lalu `TOOLS-OK` dan `SEED-VERIFY-OK`.

Ekspektasi:
- Console memuat `SEED-OK: 3 tool, 4 chart, 7 plugin connector siap di Nexus dan /opt/confluent-permata/assets`, `TOOLS-OK`, dan `SEED-VERIFY-OK`.
- Job mengunduh dari URL pinned, memverifikasi checksum di `assets/tools.sha256`, `assets/helm3.sha256`, `assets/charts.sha256`, dan `assets/plugins/SHA256SUMS-connectors.txt`, mengunggah ke Nexus REST, mengunduh ulang, lalu menyalin ke PVC.
- Helm yang di-seed adalah v3.18.4 dengan checksum `84d06a0f5ba17fd9c4d9912613453cdaa95a4f59c8baf20c195b74310b009ea6`.
- Kredensial `nexus-uploader` ditulis ke netrc sementara 0600; password tidak muncul di argumen perintah `curl` atau console.

| Artefak | Tujuan Nexus | Tujuan PVC |
|---|---|---|
| `kubectl`, `jq`, `envsubst` | `raw-hosted/tools/<name>` | `assets/tools/bin/` |
| `helm` | `raw-hosted/tools/helm3/helm` | `assets/tools/helm3/helm` |
| Chart | `helm-hosted/<name>.tgz` | `assets/charts/` |
| Plugin Connect | `raw-hosted/connectors/<zip>` | `assets/plugins/` |

- Gate awal `dev-seed` memeriksa repo `raw-hosted` dan `helm-hosted` ada dan credential `nexus-uploader` diterima. Bila gagal, job berhenti dengan pesan `GAGAL SEED`.
- Sumber tool pinned: `kubectl` v1.31.4 dari `dl.k8s.io`, `jq` 1.7.1 static dari rilis resmi jqlang, `envsubst` dari paket Debian `gettext-base_0.23.1-2_amd64.deb`, dan Helm v3.18.4 dari `get.helm.sh`.
- Bila Jenkins tidak bisa menjangkau URL sumber (air-gap), minta tim platform mengunggah artefak sekali lewat Nexus UI ke tujuan Nexus di tabel, lalu jalankan ulang `dev-seed`; Jenkins memverifikasi checksum dan menyalin ke PVC.
- Bila unggah `helm-hosted` lewat REST gagal, unggah `<name>.tgz` sekali lewat Nexus UI ke `helm-hosted`, lalu ulangi job.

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
10. Pilih **SCM** = **Git**, isi **Repository URL** `https://gitlab.com/<GITLAB-GROUP>/<GITLAB-PROJECT>.git`.
11. Pilih **Credentials** `gitlab-cfk-read`, **Branch** `*/dev`.
12. Isi **Script Path** sesuai tabel.
13. Klik **Save**.
14. Ulangi untuk setiap baris tabel. Job `dev-seed` dibuat terpisah di 0.7d dan tidak termasuk sembilan job ini.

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
- Checkout memakai HTTPS dan credential `gitlab-cfk-read`; file repo dari checkout job; tool statis, chart, plugin, dan aset lain dari `${PROJECT_DIR}/assets` hasil `dev-seed`.

## 0.9 Verifikasi sembilan job dev

1. Buka dashboard Jenkins.
2. Pastikan sembilan job dev tampil dengan nama sesuai tabel 0.8.
3. Buka tiap job, pastikan parameter String `SECRETS_ID` dan `PROJECT_DIR`, parameter Choice sesuai tabel. `traefik-dev-deploy` punya dua Choice: `TRAEFIK_CONFIRM` dan `K8S_MATRIX`.

Ekspektasi:
- Sembilan job tampil dan parameter sesuai; job `dev-seed` terpisah sudah `Success` sebelum job pipeline dijalankan.

## 0.10 Job pertama: preflight

1. Buka job `traefik-dev-deploy`.
2. Klik **Build with Parameters**.
3. Isi `TRAEFIK_CONFIRM` = `PLAN` dan `K8S_MATRIX` = `ALLOW-LAB` untuk lab, `STRICT` untuk permata.
4. Pastikan `PROJECT_DIR` = `/opt/confluent-permata` dan `SECRETS_ID` = `dev-secrets-env`.
5. Klik **Build**.
6. Klik **Console Output**, cek baris `Checkout`.
7. Cek baris `Envfile dirakit: 63 variabel`. Bila muncul `GAGAL: credential dev-secrets-env berisi N baris`, upload ulang file 13 baris di 0.7. Bila muncul `GAGAL: envfile memuat placeholder`, ganti placeholder di `env/.env.dev.template` atau credential `dev-secrets-env`.
8. Cek baris `MATRIX-OK` atau `PERINGATAN` untuk versi Kubernetes.
9. Cek baris `PRE-FLIGHT OK`.
10. Pastikan baris itu memuat namespace `epslog`.

Ekspektasi:
- Job `Success`; `PRE-FLIGHT OK` memuat versi Kubernetes, node Ready, Helm 3.x, image agent standar, image Traefik dari Nexus, RBAC ServiceAccount, dan namespace `epslog`; lab memakai `K8S_MATRIX` = `ALLOW-LAB`, permata wajib `STRICT` dengan Kubernetes 1.31; tanpa perintah terminal.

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
- Job `Success`; Secret `traefik-tls`, `traefik-dashboard-auth`, `local-registry` di `epslog`; Deployment Traefik Ready dengan externalIPs `192.168.0.81`, provider `kubernetesCRD.namespaces` hanya `epslog` dan `monitoring-dev` tanpa duplikat; wildcard diambil dari credential `dev-pki-fullchain` dan `dev-pki-privkey`; stage `Tools` mencetak `TOOLS-OK`. Pipeline dev tidak membuat atau mengubah apa pun di namespace `traefik`, `jenkins`, atau route Jenkins.

# Section 3 Confluent for Kubernetes

Referensi:
- https://docs.confluent.io/operator/3.3/co-deploy-cfk.html
- https://docs.confluent.io/operator/3.3/co-custom-registry.html
- https://github.com/helm/helm/releases/tag/v3.18.4

## 3.1 Jalankan job PLAN

1. Buka job `confluent-dev-deploy`.
2. Klik **Build with Parameters**.
3. Isi `DEPLOY_CONFIRM` = `PLAN`.
4. Pastikan `PROJECT_DIR` = `/opt/confluent-permata` dan `SECRETS_ID` = `dev-secrets-env`.
5. Klik **Build**.
6. Klik **Console Output**.

Ekspektasi:
- Job `Success`; console memuat verifikasi Secret TLS, render CRD, dan status CRD operator; PLAN tidak membuat secret dan tidak install operator. Pemeriksaan S0 sampai S8 dijalankan lewat job `confluent-pre-deployment-checklist`, bukan di job ini.

## 3.2 Jalankan pre-deployment checklist

1. Buka job `confluent-pre-deployment-checklist`.
2. Klik **Build with Parameters**, isi `CHECK_MODE` = `REPORT`, klik **Build**.
3. Buka **Console Output** dan artifact `precheck/pre-deployment-checklist.md`; cek ringkasan total, pass, fail, dan warn.
4. Ulangi dengan `CHECK_MODE` = `STRICT`; job gagal bila ada temuan critical atau major.
5. Baru lanjut ke Section 4 setelah checklist sesuai keputusan operator.

Ekspektasi:
- `REPORT` menghasilkan artifact checklist tanpa mengubah cluster.
- `STRICT` `Success` hanya bila tidak ada critical/major fail; acceptance yang disengaja dicatat di `CHECK_ACCEPTED`.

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
5. Cek baris `RBAC OK: 21 rolebinding terkelola CREATED`.
6. Ulangi dengan `RBAC_CONFIRM` = `DELETE` untuk mencabut 21 binding terkelola; cek baris `RBAC DELETE OK: 21 binding terkelola dihapus, 9 internal-* dan 0 ftest tetap`. DELETE menolak jalan bila binding `-ftest-` masih ada.
7. Setelah `DELETE`, jalankan `RBAC_CONFIRM` = `APPLY` lagi sebelum job lain butuh binding. Binding uji fungsional (`-ftest-`) tidak dibuat job ini; job `confluent-dev-functional-testing` mode `RUN` yang membuatnya.

Ekspektasi:
- Mode `DRY-RUN`: validasi server `KafkaRestClass` dan rolebinding; tidak ada resource diubah.
- Mode `APPLY`: `KAFKA_CLUSTER_ID` tercetak; 21 binding template CREATED; total 30 binding dengan 9 `internal-*`. Semua principal rolebinding memakai `RBAC_PRINCIPAL=cflt_adm`, termasuk SystemAdmin, C3, dan enam binding `suite-*`. Binding `internal-*` dibuat operator dari principal CR yang sama.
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
2. Klik **Build with Parameters**, isi `MONITORING_CONFIRM` = `PLAN`, klik **Build**.
3. Buka **Console Output**, cek baris `MODE PLAN: manifest dan nilai ter-render; tidak apply`. PLAN tidak membuat Secret, namespace, atau release.
4. Ulangi dengan `MONITORING_CONFIRM` = `APPLY`, klik **Build**, tunggu status `Success`.
5. Buka **Console Output**, cek baris `CERTS-OK`, `prometheus-server`, dan `grafana` Ready.

Ekspektasi:
- PLAN `Success` tanpa mengubah cluster.
- APPLY `Success`; Secret `traefik-tls` disinkronkan di `monitoring-dev` dari credential PKI, `grafana-admin` dan `local-registry` dibuat pipeline; namespace `monitoring-dev` berisi Prometheus dan Grafana; route `grafana-http` di `monitoring-dev` memakai `grafana.epslog.playground.id` dan dilayani Traefik di `epslog` karena providernya memantau `monitoring-dev`.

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
12. Urutan yang disarankan: `RBAC APPLY` -> functional `RUN` -> functional `DELETE`. `RBAC DELETE` dipakai terpisah untuk mencabut 21 binding terkelola. Suite dan rolebinding ftest berjalan sebagai `RBAC_PRINCIPAL=cflt_adm` di dev.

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

- Teardown Confluent menghapus resource Confluent, route Traefik milik Confluent, dan PVC. Bila release `traefik` masih terpasang di `epslog`, namespace `epslog` dipertahankan; Traefik teardown yang menghapus namespace setelahnya.
- Urutan teardown: 7.1 Confluent dan 7.2 monitoring dev harus selesai sebelum 7.3 Traefik dev.

1. Buka job `confluent-dev-teardown`.
2. Klik **Build with Parameters**, isi `TEARDOWN_CONFIRM` = `DRY-RUN`, klik **Build**.
3. Cek baris `MODE DRY-RUN: tidak ada resource dihapus.`
4. Ulangi dengan `TEARDOWN_CONFIRM` = `DELETE`, klik **Build**, tunggu status `Success`.
5. Buka **Console Output**, cek urutan Section 2a sampai 10.

Ekspektasi:
- Section 2a menghapus application resources sesuai doc `co-delete-deployment` (ClusterLink, ConfluentRolebinding, Connector, KafkaTopic, SchemaExporter, Schema, KafkaRestClass, USMAgent), lalu Section 2b komponen, Kafka, dan KRaftController.
- Section 3 mencetak `Namespace clean: tidak ada resource Confluent tersisa`; bila ada sisa, build gagal dan mencetak daftar resource untuk patch finalizer manual (Opsi A).
- Section 2e menghapus route Traefik Confluent (`kafka-*-tcp`, `controlcenter-http`, `controlcenter-transport`) dan Service `kafka-bootstrap`.
- Section 5 mencetak `Operator CFK dihapus`; Section 7 mencetak `Namespace epslog dipertahankan: release Traefik masih terpasang` atau `Namespace epslog sudah hilang` bila Traefik tidak ada.
- Section 10 mencetak `VERIFIKASI BERSIH: resource Confluent, PVC, dan PV tidak tersisa; namespace dipertahankan untuk Traefik.` saat Traefik masih ada, atau `Namespace <ns> masih ada: TIDAK` bila Traefik tidak ada.
- Gate Section 10 gagal bila kubectl tidak berfungsi atau masih ada PVC/CR/PV Confluent; tidak pernah mencetak `VERIFIKASI BERSIH` tanpa memeriksa kubectl.

## 7.2 Teardown monitoring dev

1. Buka job `confluent-dev-monitoring-teardown`.
2. Klik **Build with Parameters**, isi `MONITORING_TEARDOWN_CONFIRM` = `DRY-RUN`, klik **Build**.
3. Cek baris `MODE DRY-RUN: tidak ada resource dihapus.`
4. Ulangi dengan `MONITORING_TEARDOWN_CONFIRM` = `DELETE`.
5. Cek baris `VERIFIKASI TEARDOWN MONITORING DEV SELESAI.`

Ekspektasi:
- Namespace `monitoring-dev` hilang beserta Prometheus dan Grafana.

## 7.3 Teardown Traefik dev

1. Pastikan 7.1 dan 7.2 sudah selesai; job Traefik menolak DELETE bila `epslog` masih berisi resource Confluent atau release selain `traefik`, atau bila `monitoring-dev` masih berisi IngressRoute/IngressRouteTCP. Route dashboard Traefik milik Helm diabaikan.
2. Buka job `traefik-dev-teardown`.
3. Klik **Build with Parameters**, isi `TRAEFIK_TEARDOWN_CONFIRM` = `DRY-RUN`, klik **Build**.
4. Cek baris `MODE DRY-RUN: tidak ada resource dihapus. Target namespace epslog.`
5. Ulangi dengan `TRAEFIK_TEARDOWN_CONFIRM` = `DELETE`.
6. Cek baris `VERIFIKASI TEARDOWN TRAEFIK DEV SELESAI: namespace epslog hilang` dan `PV-DEV-BERSIH`.

Ekspektasi:
- Namespace bersama `epslog` hilang setelah Confluent dan monitoring selesai; Traefik platform di `traefik` tetap ada.
- Target tetap `epslog`. Job menolak `TEARDOWN_NS` dan namespace lain. Hanya release `traefik` yang di-uninstall.
- Mode DELETE menolak berjalan bila `epslog` masih berisi IngressRoute/IngressRouteTCP, resource Confluent, atau release Helm selain `traefik`; `monitoring-dev` juga diperiksa.

Langkah:

1. Alternatif manual hanya untuk lab yang punya akses terminal.

```bash
cd /home/cflt_adm/projects/confluent-permata/dev
./assets/tools/helm3/helm uninstall traefik -n epslog --wait --timeout=300s
kubectl delete namespace epslog --ignore-not-found --timeout=600s
# ekspektasi: namespace epslog hilang, Traefik platform di traefik tetap ada
```
