# Runbook Confluent Dev: v0.11.5

# Section 0 Persiapan

Referensi:
- https://docs.confluent.io/operator/3.3/co-supported-environments.html
- https://www.jenkins.io/doc/pipeline/steps/kubernetes/

## 0.0 Prasyarat platform

- Kubernetes, Jenkins, Nexus, StorageClass, dan Traefik platform di namespace `traefik` sudah tersedia.
- Traefik platform melayani Jenkins. Traefik dev dipasang di namespace `epslog`, sama dengan namespace Confluent dev.
- Image disimpan di Nexus. Repo GitHub hanya menyimpan pipeline, script, manifest, dan checksum.

Ekspektasi:
- Cluster, Jenkins, Nexus, StorageClass, dan Traefik platform siap dipakai.

## 0.1 Sertifikat PKI

- Tim platform/PKI membuat keypair, CSR, dan sertifikat dengan CN `cp-k8s-01.playground.id` serta SAN 23 DNS dan 5 IP.
- Operator menerima tiga file: `fullchain.pem`, `cacerts.pem`, dan `privkey.pem`.
- `fullchain.pem` berisi sertifikat server lalu sertifikat intermediate CA. File ini dipakai sebagai sertifikat TLS server.
- `cacerts.pem` berisi sertifikat root CA, dan intermediate CA bila perlu, untuk memverifikasi penerbit sertifikat. File ini tidak berisi private key.
- `privkey.pem` adalah private key pasangan `fullchain.pem`. File ini dibuat bersama CSR dan tidak dikirim ke PKI.
- Satu sertifikat dipakai semua komponen. Enam nama Secret TLS komponen berbeda, ditambah `rootca` dan `traefik-tls`.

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
- `create-secrets.sh` membuat Secret TLS dengan prefix `-tls` untuk enam komponen, ditambah `rootca` dan `traefik-tls`.
- `traefik-tls` disalin ke namespace `epslog`.
- Root CA private key tidak disimpan di repo, Jenkins, atau cluster.
- Job `confluent-pre-deployment-checklist` memeriksa rantai sertifikat dan masa berlaku.
- Job `confluent-dev-deploy` mode `APPLY` mencetak `PKI-OK` untuk setiap komponen dan `PKI-VERIFY-SELESAI`.

Referensi:
- https://docs.confluent.io/operator/3.3/co-manage-certificates.html
- https://github.com/confluentinc/confluent-kubernetes-examples/tree/master/security/production-secure-deploy

## 0.2 Tool agent Jalur B

- Image agent resmi `jenkins/inbound-agent:3398.v6017b_7079644-1-jdk21` dipakai langsung dari Nexus; tidak ada build image.
- Tool wajib: `kubectl` v1.31.4, `jq` 1.7.1 static, `envsubst` GNU gettext 0.23.1, dan Helm v3.19.5.
- Job bootstrap `confluent-dev-bootstrap` (0.7e) membaca tool dan chart dari Nexus, memverifikasi checksum, lalu menyalin ke PVC `confluent-project`: `assets/tools/bin` (`kubectl`, `jq`, `envsubst`), `assets/tools/helm3/helm`, dan `assets/charts`. Plugin connector bersifat opsional dan tidak menjadi blocker.
- Pipeline tidak mengunduh tool dari Nexus saat job berjalan. Setiap job memanggil `scripts/verify-pvc-tools.sh` untuk memastikan tool dan checksum cocok. Gate versi hanya Helm 3; kubectl, jq, dan envsubst diuji fungsional tanpa gate versi ketat.
- CFK 3.3 mendukung Kubernetes 1.28 sampai 1.36 dan Helm 3. Binary Helm dan chart Traefik diverifikasi terhadap `assets/helm3.sha256` dan `assets/charts.sha256`.

Ekspektasi:
- Repo Nexus `raw-hosted` dan `helm-hosted` tersedia.
- Job `confluent-dev-bootstrap` di 0.7e mode `APPLY` mengisi PVC dan mencetak `TOOLS-OK` serta `SEED-VERIFY-OK`.

Referensi:
- https://help.sonatype.com/en/components-api.html
- https://plugins.jenkins.io/credentials-binding/

## 0.2b Mirror image agent ke Nexus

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

## 0.4 Repo GitHub

- Repo pipeline GitHub `https://github.com/risangadlih/cfk-jenkins`, branch `dev`.
- Root repo GitHub adalah isi direktori `dev/`. `jenkins/` tetap di root repo agar **Script Path** tetap `jenkins/Jenkinsfile-...`.
- Jangan menaruh binary tool, chart, atau zip plugin di GitHub. Binary dan chart masuk Nexus, lalu di-seed ke PVC oleh job `confluent-dev-bootstrap`.

- Unggah ke GitHub: `jenkins/`, `scripts/`, `crds/`, `values/`, `docs/`, `env/.env.dev.template`, `assets/*.sha256`, `assets/images.txt`, `assets/plugins/SHA256SUMS-connectors.txt`, `.gitignore`.
- Jangan unggah: `env/dev-secrets.env`, `certs/`, `assets/tools/`, `assets/charts/*.tgz`, `assets/plugins/*.zip`, `work/`.

Langkah:

1. Buka repo GitHub `https://github.com/risangadlih/cfk-jenkins`.
2. Pastikan branch `dev` ada. Bila belum, buat lewat **Branches > New branch**.
3. Upload atau edit file repo lewat GitHub web editor sesuai daftar unggah dan daftar larangan di atas.
4. Bila repo sudah ada di tempat lain, gunakan **Import repository** atau mirror push ke GitHub.

Ekspektasi:
- Branch `dev` ada di GitHub; `jenkins/Jenkinsfile-...`, `scripts/`, `crds/`, `values/`, `env/.env.dev.template`, checksum, dan checksum connector ada di root repo.
- `env/dev-secrets.env`, `certs/`, `assets/tools/`, chart `.tgz`, zip plugin, dan `work/` tidak ada di repo.

Referensi:
- https://docs.github.com/en/repositories/creating-and-managing-repositories/creating-a-new-repository

## 0.5 Credential GitHub dan Nexus uploader

### GitHub token

Langkah:

1. Login GitHub sebagai akun `<GITHUB-SERVICE-ACCOUNT>`.
2. Buka **Settings > Developer settings > Personal access tokens > Tokens (classic)**.
3. Isi **Token name** `cfk-jenkins-dev-read`, **Expiration** 90 days, dan centang scope **repo** (hanya baca repo).
4. Klik **Generate token**, lalu salin nilai token.

### Credential Jenkins GitHub

Langkah:

1. Buka **Manage Jenkins > Credentials > System > Global > Add Credentials**.
2. Pilih **Username with password**, klik **Next**, lalu **Scope** = **Global**.
3. Isi **Username** `<GITHUB-SERVICE-ACCOUNT>`, **Password** token GitHub, **ID** `github-cfk-jenkins-read`, dan **Description** `Token baca repo GitHub cfk-jenkins`.
4. Klik **Create**.

### Credential Jenkins Nexus uploader

Langkah:

1. Pada halaman yang sama, klik **Add Credentials**.
2. Pilih **Username with password**, klik **Next**.
3. Isi **Username** `<NEXUS-UPLOAD-USER>`, **Password** akun uploader Nexus, **ID** `nexus-uploader`, dan **Description** `Uploader aset ke Nexus`.
4. Klik **Create**.

- Akun uploader Nexus wajib punya privilege `nx-component-upload`, `nx-repository-view-raw-hosted-*-edit`, `nx-repository-view-helm-hosted-*-edit`, `browse`, dan `read` pada kedua repo hosted.

Ekspektasi:
- Credential `github-cfk-jenkins-read` dan `nexus-uploader` tampil; token GitHub hanya bisa membaca repo; akun uploader bisa menulis ke `raw-hosted` dan `helm-hosted`.

Referensi:
- https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/managing-your-personal-access-tokens
- https://www.jenkins.io/doc/book/using/using-credentials/
- https://help.sonatype.com/en/uploading-components.html

## 0.6 Nilai environment dev lewat GitHub

1. Buka `https://github.com/risangadlih/cfk-jenkins`, branch `dev`.
2. Buka file `env/.env.dev.template`, klik ikon **pencil**.
3. Ganti nilai: `NAMESPACE`, `DOMAIN`, `INGRESS_VIP`, `TRAEFIK_NAMESPACE`, `STORAGE_CLASS`, `REGISTRY`, `REGISTRY_USER`, `LDAP_HOST`, `CLUSTER_NODES`, `KAFKA_NODE_*`, `KRAFT_NODE_*`, `CONNECT_NODE_*`, `SR_NODE_*`, `KSQL_NODE_*`, dan `C3_NODE`.
4. Baris tetap memakai placeholder. Nilainya diisi lewat credential `dev-secrets-env` pada 0.7.
5. Klik **Commit changes...**.
6. Di field **Commit message**, tulis pesan commit singkat.
7. Pilih **Commit directly to the `dev` branch**.
8. Klik **Commit changes**.
9. Cek daftar commit branch `dev`, commit baru tampil paling atas.

Ekspektasi:
- Commit tampil di branch `dev`. Job menolak envfile yang masih memuat placeholder `<...>`.

Referensi:
- https://docs.github.com/en/repositories/working-with-files/managing-files/editing-files

## 0.7 Credential dev-secrets-env

Langkah:

1. Buat file teks `dev-secrets.env` lewat editor teks, berisi dua baris: `export REGISTRY_PASS=<ISI-DI-SINI>` dan `export TRAEFIK_DASHBOARD_PASS=<ISI-DI-SINI>`.
2. Isi kedua placeholder dengan nilai nyata. `TRAEFIK_DASHBOARD_PASS` harus berbeda dari `REGISTRY_PASS`.
3. Buka Jenkins, klik **Manage Jenkins > Credentials > System > Global**.
4. Klik **Add Credentials**.
5. Pada **Select a type of credential**, pilih **Secret file**, klik **Next**.
6. Pada **Scope**, pilih **Global**.
7. Pada **File**, klik **Choose File**, pilih `dev-secrets.env`.
8. Isi **ID** dengan `dev-secrets-env`.
9. Isi **Description** `Development environment credentials for the Confluent Platform deployment pipeline`.
10. Klik **Create**.
11. Hapus `env/dev-secrets.env` setelah upload.

Ekspektasi:
- Credential `dev-secrets-env` bertipe Secret file dan berisi tepat 2 baris export.
- Jangan memakai Secret text karena Jenkins hanya membaca 1 baris.

## 0.7b Credential PKI

- Tiga file PKI disimpan sebagai **Secret file**, bukan di repo. Ulangi langkah 3 sampai 10 di 0.7 untuk setiap file.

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

- Dev memakai satu principal layanan LDAP, `RBAC_PRINCIPAL=cflt_adm`, untuk admin, test client, rolebinding `ftest`, runtime SR/Connect/ksqlDB/C3, akun bootstrap Kafka, MDS, dan bind LDAP.
- `LDAP_SEARCH_USER` diisi `CN=cflt_adm,OU=Confluent,DC=playground,DC=id`. Akun ini harus ada di LDAP, bisa bind dan search, dan terdaftar di role LDAP `cflt-admins` untuk Control Center.
- Tidak ada variabel akun per komponen. CR, script, dan test memakai `RBAC_PRINCIPAL` langsung.
- `cflt_adm` adalah principal layanan LDAP (`principal.type: user`), bukan Kubernetes ServiceAccount. Dev permata memakai principal layanan sendiri lewat `RBAC_PRINCIPAL`.
- Password principal memakai `NEXUS_PASS`. Hanya `TRAEFIK_DASHBOARD_PASS` yang harus berbeda dan unik.
- Untuk fresh install, tidak ada binding lama yang perlu dimigrasikan. Setelah Jenkins credential diunggah ulang, jalankan deploy dari nol lalu `RBAC_CONFIRM=APPLY`.

## 0.7d Staging artefak ke Nexus

- Lakukan sekali dari mesin yang masih memiliki akses internet sebelum jaringan Permata ditutup. Jangan commit file ke Git.
- Unduh file final ke path lokal `assets/` dan verifikasi checksum dengan `assets/tools.sha256`, `assets/helm3.sha256`, dan `assets/charts.sha256`. Connector opsional memakai `assets/plugins/SHA256SUMS-connectors.txt` bila disiapkan.

| File | Path lokal | Sumber resmi |
|---|---|---|
| `kubectl` v1.31.4 | `assets/tools/bin/kubectl` | `https://dl.k8s.io/release/v1.31.4/bin/linux/amd64/kubectl` |
| `jq` 1.7.1 | `assets/tools/bin/jq` | `https://github.com/jqlang/jq/releases/download/jq-1.7.1/jq-linux-amd64` |
| `envsubst` 0.23.1 | `assets/tools/bin/envsubst` | ekstrak dari `gettext-base_0.23.1-2_amd64.deb` Debian |
| Helm v3.19.5 | `assets/tools/helm3/helm` | ekstrak dari `https://get.helm.sh/helm-v3.19.5-linux-amd64.tar.gz` |
| Traefik 41.7.1 | `assets/charts/traefik-41.7.1.tgz` | `https://traefik.github.io/charts/traefik/traefik-41.7.1.tgz` |
| CFK 0.1718.99 | `assets/charts/confluent-for-kubernetes-0.1718.99.tgz` | `https://packages.confluent.io/helm/confluent-for-kubernetes-0.1718.99.tgz` |
| Connector zip opsional | `assets/plugins/` | hub-downloads Confluent; tidak wajib untuk bootstrap |

Langkah:

1. Buka `https://lb-svr.playground.id:8443/#browse/upload`.
2. Pilih **raw-hosted**, klik **Drop files here**, isi Directory, lalu upload:
   - `tools` + `kubectl`, `jq`, `envsubst`
   - `tools/helm3` + `helm`
   - opsional: `connectors` + zip connector yang dipilih
3. Klik **Upload component** untuk setiap file.
4. Pilih **helm-hosted**, upload `traefik-41.7.1.tgz` dan `confluent-for-kubernetes-0.1718.99.tgz`, lalu klik **Upload component**.
5. Cek Browse: `raw-hosted/tools/...`, `helm-hosted/...`, dan opsional `raw-hosted/connectors/...`.
6. Jika form helm-hosted tidak menyediakan upload chart di UI, gunakan REST `helm-hosted` dengan field `helm.asset` satu kali.

## 0.7e Job bootstrap confluent-dev-bootstrap

- Job `confluent-dev-bootstrap` terpisah dari tujuh job pipeline. Jalankan setelah image agent ada di Nexus, pod template `cflt-agent` siap, dan tiga credential Jenkins tersedia untuk job ini: `dev-secrets-env`, `github-cfk-jenkins-read`, `nexus-uploader`. Credential PKI disiapkan di 0.7b.

1. Buka **Jenkins > New Item**, isi nama `confluent-dev-bootstrap`, pilih **Pipeline**, klik **OK**.
2. Centang **This project is parameterized**, tambah String Parameter `SECRETS_ID` default `dev-secrets-env`, String Parameter `PROJECT_DIR` default `/opt/confluent-permata`, dan Choice Parameter `BOOTSTRAP_MODE` dengan nilai `DRY-RUN`, `APPLY`, `TEARDOWN` (default `DRY-RUN`).
3. Pada **Pipeline**, pilih **Pipeline script from SCM**, **SCM** = **Git**, **Repository URL** `https://github.com/risangadlih/cfk-jenkins.git`.
4. Pilih **Credentials** `github-cfk-jenkins-read`, **Branch** `*/dev`, **Script Path** `jenkins/Jenkinsfile-confluent-dev-bootstrap`, klik **Save**.
5. Klik **Build with Parameters**, pilih `BOOTSTRAP_MODE` = `DRY-RUN`, klik **Build**, tunggu status `Success`.
6. Ulangi dengan `BOOTSTRAP_MODE` = `APPLY` untuk mengisi PVC, lalu cek `SEED-OK`, `TOOLS-OK`, dan `SEED-VERIFY-OK`.
7. Untuk melepas file hasil seed dari PVC, pilih `BOOTSTRAP_MODE` = `TEARDOWN` dan cek baris `TEARDOWN-OK`.

Ekspektasi:
- `DRY-RUN`: job memeriksa repo Nexus dan credential, mengunduh artefak ke temp, memverifikasi checksum, lalu mencetak `DRY-RUN-OK` tanpa mengubah PVC.
- `APPLY`: Console memuat `SEED-OK: 3 tool, helm, 2 chart siap di Nexus dan /opt/confluent-permata/assets`, `TOOLS-OK`, dan `SEED-VERIFY-OK`.
- `TEARDOWN`: job menghapus 3 tool, helm, dan 2 chart dari PVC tanpa akses Nexus, tanpa menghapus direktori PVC, lalu mencetak `TEARDOWN-OK`; aman dijalankan berulang.
- Job membaca artefak dari Nexus, memverifikasi checksum di `assets/tools.sha256`, `assets/helm3.sha256`, dan `assets/charts.sha256`, lalu menyalin ke PVC. Connector zip tidak termasuk artefak wajib.
- Helm yang di-seed adalah v3.19.5 dengan checksum `73f2015c8527caa649e902c0c8c2acca702b21aaad9161b23ea4dc1d24ce3a66`; gate versi hanya Helm 3.
- Kredensial `nexus-uploader` ditulis ke netrc sementara 0600; password tidak muncul di argumen perintah `curl` atau console. Mode `TEARDOWN` tidak memakai kredensial Nexus.

| Artefak | Tujuan Nexus | Tujuan PVC |
|---|---|---|
| `kubectl`, `jq`, `envsubst` | `raw-hosted/tools/<name>` | `assets/tools/bin/` |
| `helm` | `raw-hosted/tools/helm3/helm` | `assets/tools/helm3/helm` |
| Chart | `helm-hosted/<name>.tgz` | `assets/charts/` |
| Plugin Connect opsional | `raw-hosted/connectors/<zip>` | `assets/plugins/` |

- Gate awal mode `DRY-RUN` dan `APPLY` memeriksa repo `raw-hosted` dan `helm-hosted` ada dan credential `nexus-uploader` diterima. Bila gagal, job berhenti dengan pesan `GAGAL SEED`.
- Semua artefak harus sudah diunggah lewat 0.7d. Bila artefak belum ada atau checksum salah, job berhenti dengan `GAGAL SEED`.
- Bila unggah `helm-hosted` lewat REST gagal, unggah `<name>.tgz` sekali lewat Nexus UI ke `helm-hosted`, lalu ulangi job.

## 0.8 Buat 7 job dev

Langkah:

1. Buka **Jenkins > New Item**, isi nama sesuai tabel, pilih **Pipeline**, klik **OK**.
2. Centang **This project is parameterized**. Tambah String Parameter `SECRETS_ID` default `dev-secrets-env` dan `PROJECT_DIR` default `/opt/confluent-permata`.
3. Tambah Choice Parameter sesuai kolom Parameter dan Nilai pada tabel.
4. Pada **Pipeline**, pilih **Pipeline script from SCM**, isi **SCM** = **Git**, **Repository URL** `https://github.com/risangadlih/cfk-jenkins.git`, **Credentials** `github-cfk-jenkins-read`, **Branch** `*/dev`, dan **Script Path** sesuai tabel.
5. Klik **Save**. Ulangi untuk tujuh baris tabel. Job `confluent-dev-bootstrap` dibuat terpisah di 0.7e.
6. Untuk job lama, buka **Configure**, hapus parameter Choice yang tidak ada di tabel, lalu klik **Save**.

| Job | Script Path | Parameter | Nilai |
|---|---|---|---|
| `traefik-dev-deploy` | `jenkins/Jenkinsfile-traefik-dev-deploy` | `TRAEFIK_CONFIRM` | `PLAN`, `APPLY` |
| `traefik-dev-teardown` | `jenkins/Jenkinsfile-traefik-dev-teardown` | `TRAEFIK_TEARDOWN_CONFIRM` | `DRY-RUN`, `DELETE` |
| `confluent-dev-deploy` | `jenkins/Jenkinsfile-confluent-dev-deploy` | `DEPLOY_CONFIRM` | `PLAN`, `APPLY` |
| `confluent-dev-rbac` | `jenkins/Jenkinsfile-confluent-dev-rbac` | `RBAC_CONFIRM` | `DRY-RUN`, `APPLY`, `DELETE` |
| `confluent-dev-teardown` | `jenkins/Jenkinsfile-confluent-dev-teardown` | `TEARDOWN_CONFIRM` | `DRY-RUN`, `DELETE` |
| `confluent-dev-functional-testing` | `jenkins/Jenkinsfile-confluent-dev-functional-testing` | `FUNCTIONAL_CONFIRM` | `DRY-RUN`, `RUN`, `DELETE` |
| `confluent-pre-deployment-checklist` | `jenkins/Jenkinsfile-confluent-pre-deployment-checklist` | `CHECK_MODE` | `REPORT`, `STRICT` |

Ekspektasi:
- Checkout memakai HTTPS GitHub dan credential `github-cfk-jenkins-read`; file repo dari checkout job; tool statis, chart, dan aset lain dari `${PROJECT_DIR}/assets` hasil `confluent-dev-bootstrap`; plugin connector opsional.

## 0.9 Verifikasi tujuh job dev

1. Buka dashboard Jenkins.
2. Pastikan tujuh job dev tampil dengan nama sesuai tabel 0.8.
3. Buka tiap job, pastikan parameter String `SECRETS_ID` dan `PROJECT_DIR`, parameter Choice sesuai tabel. `traefik-dev-deploy` punya satu Choice: `TRAEFIK_CONFIRM`.

Ekspektasi:
- Tujuh job tampil dan parameter sesuai; job `confluent-dev-bootstrap` terpisah sudah `Success` sebelum job pipeline dijalankan.

## 0.10 Job pertama: preflight

1. Buka job `traefik-dev-deploy`.
2. Klik **Build with Parameters**.
3. Isi `TRAEFIK_CONFIRM` = `PLAN`.
4. Pastikan `PROJECT_DIR` = `/opt/confluent-permata` dan `SECRETS_ID` = `dev-secrets-env`.
5. Klik **Build**.
6. Klik **Console Output**, cek baris `Checkout`.
7. Cek baris `Envfile dirakit: 44 variabel`. Bila muncul `GAGAL: credential dev-secrets-env berisi N baris`, upload ulang file 2 baris di 0.7. Bila muncul `GAGAL: envfile memuat placeholder`, ganti placeholder di `env/.env.dev.template` atau credential `dev-secrets-env`.
8. Cek baris `K8S-OK: v1.31.4 (didukung 1.28-1.36)`.
9. Cek baris `PRE-FLIGHT OK`.
10. Pastikan baris itu memuat namespace `epslog`.

Ekspektasi:
- Job `Success`; `PRE-FLIGHT OK` memuat versi Kubernetes v1.31.4 dalam rentang didukung 1.28 sampai 1.36, node Ready, Helm 3.x, image agent standar, image Traefik dari Nexus, RBAC ServiceAccount, dan namespace `epslog`; tanpa perintah terminal.

# Section 1 Traefik Dev

Referensi:
- https://doc.traefik.io/traefik/routing/providers/kubernetes-crd/
- https://doc.traefik.io/traefik/middlewares/http/basicauth/
- https://kubernetes.io/docs/concepts/services-networking/service/#external-ips

## 1.1 Jalankan job APPLY

1. Buka job `traefik-dev-deploy`.
2. Klik **Build with Parameters**, isi `TRAEFIK_CONFIRM` = `APPLY`.
3. Klik **Build**.
4. Klik **Console Output**, cek baris `VIP menjawab HTTP`.

Ekspektasi:
- Job `Success`; Secret `traefik-tls`, `traefik-dashboard-auth`, `local-registry` di `epslog`; Deployment Traefik Ready dengan externalIPs `192.168.0.81`, provider `kubernetesCRD.namespaces` hanya `epslog`; dashboard dev memakai host `traefik-dev.${DOMAIN}` dan diakses lewat VIP dev `192.168.0.81`, bukan host `traefik.${DOMAIN}` milik platform; wildcard diambil dari credential `dev-pki-fullchain` dan `dev-pki-privkey`; stage `Tools` mencetak `TOOLS-OK`. Pipeline dev tidak membuat atau mengubah apa pun di namespace `traefik`, `jenkins`, atau route Jenkins.

# Section 2 Confluent for Kubernetes

Referensi:
- https://docs.confluent.io/operator/3.3/co-deploy-cfk.html
- https://docs.confluent.io/operator/3.3/co-custom-registry.html
- https://github.com/helm/helm/releases/tag/v3.19.5

## 2.1 Jalankan job PLAN

1. Buka job `confluent-dev-deploy`.
2. Klik **Build with Parameters**.
3. Isi `DEPLOY_CONFIRM` = `PLAN`.
4. Pastikan `PROJECT_DIR` = `/opt/confluent-permata` dan `SECRETS_ID` = `dev-secrets-env`.
5. Klik **Build**.
6. Klik **Console Output**.

Ekspektasi:
- Job `Success`; console memuat verifikasi Secret TLS, render CRD, dan status CRD operator; PLAN tidak membuat secret dan tidak install operator. Pemeriksaan S0 sampai S8 dijalankan lewat job `confluent-pre-deployment-checklist`, bukan di job ini.

## 2.2 Jalankan pre-deployment checklist

1. Buka job `confluent-pre-deployment-checklist`.
2. Klik **Build with Parameters**, isi `CHECK_MODE` = `REPORT`, klik **Build**.
3. Buka **Console Output** dan artifact `precheck/pre-deployment-checklist.md`; cek ringkasan total, pass, fail, dan warn.
4. Ulangi dengan `CHECK_MODE` = `STRICT`; job gagal bila ada temuan critical atau major.
5. Baru lanjut ke Section 3 setelah checklist sesuai keputusan operator.

Ekspektasi:
- `REPORT` menghasilkan artifact checklist tanpa mengubah cluster.
- Hasil checklist memuat `S1-k8s` PASS untuk Kubernetes dalam rentang 1.28 sampai 1.36; di luar rentang menjadi critical fail.
- `STRICT` `Success` hanya bila tidak ada critical/major fail; acceptance yang disengaja dicatat di `CHECK_ACCEPTED`.

# Section 3 Deploy Confluent

Referensi:
- https://docs.confluent.io/operator/3.3/co-deploy-kafka.html
- https://docs.confluent.io/operator/3.3/co-kraft.html
- https://docs.confluent.io/operator/3.3/co-rbac.html

## 3.1 Apply lewat Jenkins

1. Buka job `confluent-dev-deploy`.
2. Klik **Build with Parameters**, isi `DEPLOY_CONFIRM` = `APPLY`.
3. Pastikan `SECRETS_ID` = `dev-secrets-env`.
4. Klik **Build**, tunggu status `Success`.

- Pastikan job `traefik-dev-deploy` sudah `Success` (APPLY); `Pre-flight` job deploy gagal bila deployment `traefik` tidak ada di `TRAEFIK_NAMESPACE`.
- Ganti `STORAGE_CLASS` sebelum APPLY pertama. PVC tidak berpindah StorageClass setelah ter-deploy; kalau salah, teardown dulu.

Ekspektasi:
- Console memuat `ASSETS-OK`, `Pre-flight OK`, `PKI-OK` untuk 6 secret komponen, `CERTS-DEPLOY-OK` setelah Secret lengkap, apply Kafka, KRaft, Schema Registry, Connect, ksqlDB, Control Center, lalu `CR-READY-OK`; Secret TLS, credential, mds-token, dan pull secret dibuat pipeline dari credential PKI; `KAFKA_CLUSTER_ID` diisi dari status Kafka saat apply; plugin Connect diunduh dari Nexus dengan checksum SHA512; tanpa kredensial tercetak di console. Rolebinding dan uji C3/functional dijalankan job `confluent-dev-rbac` dan `confluent-dev-functional-testing`, bukan di job ini.

## 3.2 Jalankan job RBAC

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

## 3.3 Gate CR ready

1. Buka build terakhir job `confluent-dev-deploy`.
2. Buka **Console Output**, cek baris `CR-READY-OK`.

Ekspektasi:
- Baris `CR-READY-OK: lima CR cluster-ready, semua pod READY dan Running`.

## 3.4 Routing

1. Buka **Console Output** build terakhir, cari baris apply `traefik-routes.yaml` dan `bootstrap-service.yaml`.

Ekspektasi:
- Route Kafka TCP dan HTTP Control Center diterapkan ke `epslog` memakai secret `traefik-tls`.

# Section 4 Validasi

Referensi:
- https://docs.confluent.io/platform/8.3/

## 4.1 Jalankan functional testing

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

# Section 5 Teardown Dev

Referensi:
- https://docs.confluent.io/operator/3.3/co-delete-deployment.html
- https://kubernetes.io/docs/concepts/overview/working-with-objects/namespaces/

## 5.1 Teardown Confluent

- Teardown Confluent menghapus resource Confluent, route Traefik milik Confluent, dan PVC. Bila release `traefik` masih terpasang di `epslog`, namespace `epslog` dipertahankan; Traefik teardown yang menghapus namespace setelahnya.
- Urutan teardown: 5.1 Confluent harus selesai sebelum 5.2 Traefik dev.

1. Buka job `confluent-dev-teardown`.
2. Klik **Build with Parameters**, isi `TEARDOWN_CONFIRM` = `DRY-RUN`, klik **Build**.
3. Cek baris `MODE DRY-RUN: tidak ada resource dihapus.`
4. Ulangi dengan `TEARDOWN_CONFIRM` = `DELETE`, klik **Build**, tunggu status `Success`.
5. Buka **Console Output**, cek urutan Section 2a sampai 10.

Ekspektasi:
- Section 2a menghapus application resources sesuai doc `co-delete-deployment` (ClusterLink, ConfluentRolebinding non-internal, Connector, KafkaTopic, SchemaExporter, Schema, USMAgent) dan pod `test-client`; Section 2b menghapus komponen; Section 2c menunggu ConfluentRolebinding bersih lalu menghapus KafkaRestClass; Section 2d menghapus Kafka dan KRaftController. Binding `internal-*` dikelola operator dan tidak dihapus manual.
- Section 3 mencetak `Namespace clean: tidak ada resource Confluent tersisa`; bila ada sisa, build gagal dan mencetak daftar resource untuk patch finalizer manual (Opsi A).
- Section 2e menghapus route Traefik Confluent (`kafka-*-tcp`, `controlcenter-http`, `controlcenter-transport`) dan Service `kafka-bootstrap`.
- Section 5 mencetak `Operator CFK dihapus`; Section 7 mencetak `Namespace epslog dipertahankan: release Traefik masih terpasang` atau `Namespace epslog sudah hilang` bila Traefik tidak ada.
- Section 10 mencetak `VERIFIKASI BERSIH: resource Confluent, PVC, dan PV tidak tersisa; namespace dipertahankan untuk Traefik.` saat Traefik masih ada, atau `Namespace <ns> masih ada: TIDAK` bila Traefik tidak ada.
- Gate Section 10 gagal bila kubectl tidak berfungsi atau masih ada PVC/CR/PV Confluent; tidak pernah mencetak `VERIFIKASI BERSIH` tanpa memeriksa kubectl.

## 5.2 Teardown Traefik dev

1. Pastikan 5.1 sudah selesai; job Traefik menolak DELETE bila `epslog` masih berisi resource Confluent atau release selain `traefik`. Route dashboard Traefik milik Helm diabaikan.
2. Buka job `traefik-dev-teardown`.
3. Klik **Build with Parameters**, isi `TRAEFIK_TEARDOWN_CONFIRM` = `DRY-RUN`, klik **Build**.
4. Cek baris `MODE DRY-RUN: tidak ada resource dihapus. Target namespace epslog.`
5. Ulangi dengan `TRAEFIK_TEARDOWN_CONFIRM` = `DELETE`.
6. Cek baris `VERIFIKASI TEARDOWN TRAEFIK DEV SELESAI: namespace epslog hilang` dan `PV-DEV-BERSIH`.

Ekspektasi:
- Namespace bersama `epslog` hilang setelah Confluent selesai; Traefik platform di `traefik` tetap ada.
- Target tetap `epslog`. Job menolak `TEARDOWN_NS` dan namespace lain. Hanya release `traefik` yang di-uninstall.
- Mode DELETE menolak berjalan bila `epslog` masih berisi IngressRoute/IngressRouteTCP, resource Confluent, atau release Helm selain `traefik`.
