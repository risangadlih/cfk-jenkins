# Runbook Confluent Permata Manual: v2.12.0

# Section 0 Persiapan

Referensi:
- https://kubernetes.io/docs/setup/production-environment/tools/kubeadm/install-kubeadm/
- https://docs.tigera.io/calico/latest/getting-started/kubernetes/self-managed-onprem/onpremises
- https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9
- https://docs.github.com/en/repositories/creating-and-managing-repositories/creating-a-new-repository
- https://docs.github.com/en/authentication/connecting-to-github-with-ssh/managing-deploy-keys
- https://docs.github.com/en/authentication/troubleshooting-ssh/using-ssh-over-the-https-port

## 0.0 Bootstrap host operator dan repository GitHub

```bash
hostname -f
ip -4 -o addr show scope global | awk '{print $2, $4}'
# ekspektasi: cp-k8s-01 dan 192.168.0.80
```

### 0.0.1 Jaringan dan paket

```bash
getent hosts github.com
timeout 10 bash -c '</dev/tcp/github.com/22' && echo SSH-22-OK
timeout 10 bash -c '</dev/tcp/github.com/443' && echo HTTPS-443-OK
curl -sI https://github.com | head -1
# ekspektasi: SSH-22-OK dan HTTPS-443-OK
```

```bash
sudo dnf install -y git openssh-clients curl ca-certificates rsync
command -v git ssh curl rsync
# ekspektasi: empat path tercetak
```

### 0.0.2 Buat repository lewat UI GitHub

Nilai yang diisi:

| Field | Nilai |
|---|---|
| Owner | `risangadlih` |
| Repository name | `cfk-jenkins` |
| Description | `Confluent Platform 8.3.2 dan CFK 3.3.1 di Kubernetes Permata` |
| Visibility | Private |
| Initialize with README | tidak dicentang |
| Add .gitignore | tidak dicentang |
| Choose a license | tidak dicentang |
| Hash algorithm | SHA-1, sama dengan repo lokal |

Langkah:

1. Login ke GitHub dengan akun `risangadlih`. Akun harus punya izin membuat repository.
2. Buka `https://github.com/new`, atau klik **+** di kanan atas lalu **New repository**.
3. Pada **Owner**, pilih `risangadlih`.
4. Isi **Repository name** dengan `cfk-jenkins`.
5. Isi **Description** `Confluent Platform 8.3.2 dan CFK 3.3.1 di Kubernetes Permata`.
6. Pilih **Private**.
7. Pada **Initialize this repository with**, biarkan **Add a README file**, **Add .gitignore**, dan **Choose a license** tidak dicentang. Repo diisi dari mesin lokal, bukan UI.
8. Pada **Choose a hash algorithm**, pilih **SHA-1**.
9. Klik **Create repository**.
10. Halaman **Quick setup** muncul. Pada tab **SSH**, salin `git@github.com:risangadlih/cfk-jenkins.git`. Jangan jalankan perintah Quick setup, karena push dilakukan dari working tree bersih di Section 0.0.4.

Ekspektasi:

- Halaman repo kosong, tanpa commit, dan menampilkan petunjuk Quick setup.
- Default branch dan proteksi diatur pada 0.0.5 setelah push.
- Deploy key ditambahkan pada 0.0.3.

Referensi:
- https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/managing-repository-settings/setting-repository-visibility

```bash
sudo dnf install -y 'dnf-command(config-manager)'
sudo dnf config-manager --add-repo https://cli.github.com/packages/rpm/gh-cli.repo
sudo dnf install -y gh
gh auth login
gh repo create risangadlih/cfk-jenkins --private
# ekspektasi: repo private dibuat
```

### 0.0.3 Deploy key untuk cp-k8s-01

```bash
# di cp-k8s-01
ssh-keygen -t ed25519 -C "cp-k8s-01-cfk-jenkins" -f ~/.ssh/github_cfk_jenkins -N ''
cat ~/.ssh/github_cfk_jenkins.pub
# ekspektasi: dua file key dibuat, public key tercetak
```

1. Buka repository `risangadlih/cfk-jenkins`.
2. Klik **Settings**. Jika tab tidak terlihat, buka menu **...** lalu **Settings**.
3. Pada sidebar kiri, klik **Deploy keys**.
4. Klik **Add deploy key**.
5. Isi **Title** dengan `cp-k8s-01-cfk-jenkins`.
6. Tempel isi `~/.ssh/github_cfk_jenkins.pub` ke **Key**.
7. Biarkan **Allow write access** tidak dicentang, karena key hanya untuk clone dan pull.
8. Klik **Add key**.

Ekspektasi:

- Deploy key `cp-k8s-01-cfk-jenkins` muncul di daftar dengan akses read-only.
- Key yang sama tidak dipakai untuk repository lain.
- Perubahan izin dilakukan dengan **Delete** lalu **Add deploy key** ulang, bukan edit key.

```bash
# cocokkan fingerprint host dengan doc resmi, jangan terima begitu saja
cat >> ~/.ssh/config <<'EOF'
Host github.com
  IdentityFile ~/.ssh/github_cfk_jenkins
  IdentitiesOnly yes
EOF
chmod 600 ~/.ssh/config
ssh -T git@github.com
# ekspektasi: "successfully authenticated" tanpa shell access, exit 1
```

### 0.0.4 Push repository dari history bersih

1. Buka repository `risangadlih/cfk-jenkins`.
2. Klik **Settings**, lalu **Deploy keys**.
3. Pada baris key `cp-k8s-01-cfk-jenkins`, klik **Delete**, lalu konfirmasi.
4. Klik **Add deploy key**.
5. Isi **Title** dengan `cp-k8s-01-cfk-jenkins`.
6. Tempel isi `~/.ssh/github_cfk_jenkins.pub` ke **Key**.
7. Centang **Allow write access**.
8. Klik **Add key**.

Ekspektasi:

- Key baru tampil dengan izin write pada repo ini.
- Key lama sudah tidak ada di daftar.

```bash
# di cp-k8s-01; key read-only, aktifkan write access lewat langkah di atas
# wajib: jangan push history lama, private key ada di certs/
CLEAN=/tmp/cfk-jenkins-clean
rm -rf "${CLEAN}"; mkdir -p "${CLEAN}"
rsync -a --exclude=.git --exclude=work --exclude=backups --exclude=secrets \
  --exclude=__pycache__ --exclude=.env.permata --exclude='.env.permata-*' \
  /home/cflt_adm/projects/confluent-permata/ "${CLEAN}/"
find "${CLEAN}/certs" -type f ! -name README.md -delete 2>/dev/null || true
rm -f "${CLEAN}"/assets/charts/*.tgz "${CLEAN}"/assets/plugins/*.zip
rm -rf "${CLEAN}/assets/tools"
cd "${CLEAN}"
git init -b master
git add -A
git ls-files | grep -E '^certs/.*\.(key|crt)$|^assets/(charts/.*\.tgz|plugins/.*\.zip|tools/)|^\.env\.permata$' \
  && { echo "GAGAL: artefak sensitif masih tracked"; exit 1; }
git ls-files --error-unmatch .env.permata.example >/dev/null \
  || { echo "GAGAL: .env.permata.example tidak ikut ter-track"; exit 1; }
git commit -m "chore: initial clean repository"
git remote add origin git@github.com:risangadlih/cfk-jenkins.git
# fetch dulu: repo bisa sudah berisi commit dari percobaan sebelumnya
git fetch origin
# force-with-lease hanya menimpa bila remote masih di commit yang diharapkan
git push -u origin master --force-with-lease
# ekspektasi: push sukses, template env ikut, tanpa private key atau binary aset
```

1. Buka **Settings > Deploy keys** pada repo yang sama.
2. Klik **Delete** pada key `cp-k8s-01-cfk-jenkins`, lalu konfirmasi.
3. Klik **Add deploy key**.
4. Isi **Title** dengan `cp-k8s-01-cfk-jenkins`.
5. Tempel isi `~/.ssh/github_cfk_jenkins.pub` ke **Key**.
6. Biarkan **Allow write access** tidak dicentang.
7. Klik **Add key**.

Ekspektasi:

- Key tampil lagi tanpa izin write.
- Push berikutnya ditolak dengan pesan read-only.
- `git fetch` dari `cp-k8s-01` tetap berhasil.

```bash
ssh -T git@github.com
git -C /tmp/cfk-jenkins-clean rev-parse HEAD origin/master
git -C /tmp/cfk-jenkins-clean ls-remote --heads origin
git -C /tmp/cfk-jenkins-clean push --dry-run origin HEAD:refs/heads/write-probe
# ekspektasi: authenticated, dua hash sama, refs/heads/master, lalu push ditolak read-only
```

### 0.0.5 Setelah push

1. Buka halaman utama repo, lalu pastikan dropdown branch menampilkan `master`.

Ekspektasi:

- Dropdown branch menampilkan `master`. Branch pertama yang di-push menjadi default.
- Default branch tidak perlu diubah karena repo hanya punya satu branch.
- Ruleset dan code security tidak wajib. Pada repo private plan Free keduanya tidak tersedia.

### 0.0.6 Clone di cp-k8s-01

```bash
# clone hanya untuk node yang belum punya salinan kerja
test ! -e /home/cflt_adm/projects/confluent-permata && echo "TARGET-BELUM-ADA"
# ekspektasi: TARGET-BELUM-ADA; bila direktori sudah ada, lewati clone dan pakai 0.0.7
```

```bash
mkdir -p /home/cflt_adm/projects
git clone git@github.com:risangadlih/cfk-jenkins.git \
  /home/cflt_adm/projects/confluent-permata
cd /home/cflt_adm/projects/confluent-permata
for P in .env.permata.example values scripts jenkins crs tests runbook-confluent-v*.md; do
  [ -e "${P}" ] || { echo "GAGAL: ${P} tidak ada setelah clone"; exit 1; }
done
# ekspektasi: clone sukses dan semua path wajib ada
```

### 0.0.7 Adopsi direktori yang sudah ada

```bash
# host operator yang sudah berisi salinan kerja, bukan node baru
cd /home/cflt_adm/projects/confluent-permata
mkdir -p /home/cflt_adm/backups/confluent-permata
mv .git /home/cflt_adm/backups/confluent-permata/git-history-lama-$(date +%Y%m%d-%H%M%S)
# ekspektasi: .git lama diarsipkan, berkas kerja tidak berubah
```

```bash
cd /home/cflt_adm/projects/confluent-permata
git init -b master
git remote add origin git@github.com:risangadlih/cfk-jenkins.git
git fetch origin
git reset --mixed origin/master
git rev-parse --abbrev-ref HEAD
git log --oneline -1
git status --short
# ekspektasi: master, commit 721485e, hanya berkas lokal yang belum masuk repo tampil modified
```

### 0.0.8 Push perubahan berikutnya

1. Buka **Settings > Deploy keys**.
2. Klik **Delete** pada key `cp-k8s-01-cfk-jenkins`, lalu konfirmasi.
3. Klik **Add deploy key**.
4. Isi **Title** dengan `cp-k8s-01-cfk-jenkins`.
5. Tempel isi `~/.ssh/github_cfk_jenkins.pub` ke **Key**.
6. Centang **Allow write access**.
7. Klik **Add key**.

Ekspektasi:

- Key tampil dengan izin write.
- Salinan kerja sudah ada, dari clone 0.0.6 atau adopsi 0.0.7.

```bash
# GitHub tidak bisa mengedit deploy key: hapus lalu tambah ulang tiap push
cd /home/cflt_adm/projects/confluent-permata
git status --short
git add -A
git commit -m "chore: perbarui project" || echo "TIDAK-ADA-PERUBAHAN"
git push origin master
# ekspektasi: push sukses, commit baru tampak di GitHub
```

1. Buka **Settings > Deploy keys**.
2. Klik **Delete** pada key yang sama, lalu konfirmasi.
3. Klik **Add deploy key**.
4. Isi **Title** dengan `cp-k8s-01-cfk-jenkins`.
5. Tempel isi `~/.ssh/github_cfk_jenkins.pub` ke **Key**.
6. Biarkan **Allow write access** tidak dicentang.
7. Klik **Add key**.

Ekspektasi:

- Key tampil tanpa izin write.
- Push berikutnya ditolak, fetch tetap berhasil.

```bash
cd /home/cflt_adm/projects/confluent-permata
git fetch && echo "FETCH-OK"
git push --dry-run origin HEAD:refs/heads/write-probe
# ekspektasi: FETCH-OK, lalu push ditolak read-only
```

## 0.1 Nilai hardcode

| Item | Nilai |
|---|---|
| Namespace Confluent | `confluent-permata` |
| Namespace Jenkins | `jenkins` |
| Namespace Traefik | `traefik` |
| Namespace cert-manager | `cert-manager` |
| Namespace local-path | `local-path-storage` |
| Domain | `permata.playground.id` |
| Nexus | `lb-svr.playground.id:8082` |
| Ingress VIP | `192.168.0.80` |
| Kafka node | `cp-k8s-02.playground.id`, `cp-k8s-03.playground.id`, `cp-k8s-04.playground.id` |
| Connect node | `cp-k8s-05.playground.id` |
| Control Center node | `cp-k8s-06.playground.id` |
| StorageClass | `local-path` |
| Provisioner | `rancher/local-path-provisioner:v0.0.37` |
| OSD node | `cp-k8s-02.playground.id`, `cp-k8s-03.playground.id`, `cp-k8s-04.playground.id` |
| Data path | `/data/local-path-provisioner` per node |
| Pod CIDR | `10.244.0.0/16` |
| Service CIDR | `10.96.0.0/12` |
| Kubernetes | `v1.37.1` |
| containerd | `2.4.1` |
| LDAP | `wins-svr.playground.id:636` |

### 0.1.1 Password dan .env.permata

```bash
# satu terminal, jangan ditutup sampai selesai
read -r -p "Username LDAP bind (svc-cflt-mds): " LDAP_SEARCH_USER
read -r -s -p "Password LDAP bind: " LDAP_SEARCH_PASSWORD; echo
read -r -p "Username Nexus admin [admin]: " REGISTRY_USER; REGISTRY_USER="${REGISTRY_USER:-admin}"
read -r -s -p "Password Nexus admin: " REGISTRY_PASS; echo
read -r -s -p "Password KAFKA_USER: " KAFKA_PASS; echo
read -r -s -p "Password SR_CLIENT_USER: " SR_CLIENT_PASS; echo
read -r -s -p "Password CONNECT_CLIENT_USER: " CONNECT_CLIENT_PASS; echo
read -r -s -p "Password KSQL_CLIENT_USER: " KSQL_CLIENT_PASS; echo
read -r -s -p "Password C3_CLIENT_USER: " C3_CLIENT_PASS; echo
read -r -s -p "Password admin Jenkins: " JENKINS_ADMIN_PASS; echo
read -r -s -p "Password dashboard Traefik: " TRAEFIK_DASHBOARD_PASS; echo
read -r -s -p "Password admin Grafana: " GRAFANA_ADMIN_PASS; echo
# MDS_ADMIN_USER dan LDAP_SEARCH_USER adalah akun AD yang sama (svc-cflt-mds).
MDS_ADMIN_USER="${LDAP_SEARCH_USER}"
MDS_ADMIN_PASS="${LDAP_SEARCH_PASSWORD}"
JENKINS_ADMIN_USER="${JENKINS_ADMIN_USER:-admin}"
TRAEFIK_DASHBOARD_USER="${TRAEFIK_DASHBOARD_USER:-admin}"
GRAFANA_ADMIN_USER="${GRAFANA_ADMIN_USER:-admin}"
# ekspektasi: semua variabel password terisi, tidak ada yang tercetak
```

```bash
cd /home/cflt_adm/projects/confluent-permata
[ -f .env.permata ] || cp .env.permata.example .env.permata
chmod 600 .env.permata
export LDAP_SEARCH_USER REGISTRY_USER LDAP_SEARCH_PASSWORD REGISTRY_PASS \
  KAFKA_PASS SR_CLIENT_PASS CONNECT_CLIENT_PASS KSQL_CLIENT_PASS C3_CLIENT_PASS \
  JENKINS_ADMIN_PASS TRAEFIK_DASHBOARD_PASS MDS_ADMIN_USER MDS_ADMIN_PASS \
  JENKINS_ADMIN_USER TRAEFIK_DASHBOARD_USER
python3 - <<'PY'
import os, re
from pathlib import Path
p = Path(".env.permata")
s = p.read_text()
values = {
    "LDAP_SEARCH_USER": os.environ["LDAP_SEARCH_USER"],
    "LDAP_SEARCH_PASSWORD": os.environ["LDAP_SEARCH_PASSWORD"],
    "MDS_ADMIN_USER": os.environ["MDS_ADMIN_USER"],
    "MDS_ADMIN_PASS": os.environ["MDS_ADMIN_PASS"],
    "KAFKA_PASS": os.environ["KAFKA_PASS"],
    "SR_CLIENT_PASS": os.environ["SR_CLIENT_PASS"],
    "CONNECT_CLIENT_PASS": os.environ["CONNECT_CLIENT_PASS"],
    "KSQL_CLIENT_PASS": os.environ["KSQL_CLIENT_PASS"],
    "C3_CLIENT_PASS": os.environ["C3_CLIENT_PASS"],
    "REGISTRY_USER": os.environ["REGISTRY_USER"],
    "REGISTRY_PASS": os.environ["REGISTRY_PASS"],
    "NEXUS_USER": os.environ["REGISTRY_USER"],
    "NEXUS_PASS": os.environ["REGISTRY_PASS"],
    "REGISTRY_LEGACY_USER": os.environ["REGISTRY_USER"],
    "REGISTRY_LEGACY_PASS": os.environ["REGISTRY_PASS"],
    "JENKINS_ADMIN_USER": os.environ["JENKINS_ADMIN_USER"],
    "JENKINS_ADMIN_PASS": os.environ["JENKINS_ADMIN_PASS"],
    "TRAEFIK_DASHBOARD_USER": os.environ["TRAEFIK_DASHBOARD_USER"],
    "TRAEFIK_DASHBOARD_PASS": os.environ["TRAEFIK_DASHBOARD_PASS"],
    "GRAFANA_ADMIN_USER": os.environ["GRAFANA_ADMIN_USER"],
    "GRAFANA_ADMIN_PASS": os.environ["GRAFANA_ADMIN_PASS"],
}
def q(v):
    return '"' + v.replace('\\', '\\\\').replace('"', '\\"').replace('$', '\\$').replace('`', '\\`') + '"'
for key, val in values.items():
    s = re.sub(rf'^export {key}=.*$', f'export {key}={q(val)}', s, flags=re.M)
p.write_text(s)
PY
bash -n .env.permata
if grep -qE '^export .*(<ISI-DI-SINI>|<PASSWORD-)' .env.permata; then
  echo "GAGAL: placeholder .env.permata masih ada"
  exit 1
fi
# Kunci yang wajib ada dan tidak kosong. Kunci yang hilang tidak lolos hanya
# karena bash -n valid.
MISSING=""
for K in LDAP_SEARCH_USER LDAP_SEARCH_PASSWORD MDS_ADMIN_USER MDS_ADMIN_PASS \
         KAFKA_PASS SR_CLIENT_PASS CONNECT_CLIENT_PASS KSQL_CLIENT_PASS C3_CLIENT_PASS \
         REGISTRY_USER REGISTRY_PASS NEXUS_USER NEXUS_PASS JENKINS_ADMIN_USER \
         JENKINS_ADMIN_PASS TRAEFIK_DASHBOARD_USER TRAEFIK_DASHBOARD_PASS \
         GRAFANA_ADMIN_USER GRAFANA_ADMIN_PASS PLATFORM_ADMINS CHECK_ACCEPTED \
         MONITORING_NAMESPACE; do
  V=$(grep -c "^export ${K}=" .env.permata || true)
  [ "${V}" -eq 1 ] || MISSING="${MISSING} ${K}"
done
[ -z "${MISSING}" ] || { echo "GAGAL: kunci hilang atau ganda:${MISSING}"; exit 1; }
SECRET_N=$(grep -cE '^export (NEXUS_PASS|REGISTRY_PASS|REGISTRY_LEGACY_PASS|LDAP_SEARCH_PASSWORD|KAFKA_PASS|MDS_ADMIN_PASS|SR_CLIENT_PASS|CONNECT_CLIENT_PASS|KSQL_CLIENT_PASS|C3_CLIENT_PASS|JENKINS_ADMIN_PASS|TRAEFIK_DASHBOARD_PASS|GRAFANA_ADMIN_PASS)=' .env.permata)
[ "${SECRET_N}" -eq 13 ] || { echo "GAGAL: rahasia ${SECRET_N}, harus 13"; exit 1; }
echo "ENV-SIAP ${SECRET_N} rahasia"
# ekspektasi: ENV-SIAP dan bash -n tanpa error
```

### 0.1.2 Pisahkan config dan rahasia untuk Jenkins

```bash
# pipeline tidak membaca .env.permata di PVC
# config dan rahasia dirakit per job, lalu dihapus di finally
cd /home/cflt_adm/projects/confluent-permata
mkdir -p work
SECRETS='NEXUS_PASS|REGISTRY_PASS|REGISTRY_LEGACY_PASS|LDAP_SEARCH_PASSWORD|KAFKA_PASS|MDS_ADMIN_PASS|SR_CLIENT_PASS|CONNECT_CLIENT_PASS|KSQL_CLIENT_PASS|C3_CLIENT_PASS|JENKINS_ADMIN_PASS|TRAEFIK_DASHBOARD_PASS|GRAFANA_ADMIN_PASS'
{ printf '# values/permata-config.env - Variabel NON-RAHASIA lingkungan Confluent Permata.\n# Rahasia ada di Jenkins credential file "permata-secrets-env" (lihat runbook 0.1.1).\n'; grep -vE "^export ($SECRETS)=" .env.permata; } > values/permata-config.env
printf '# permata-secrets-env - hanya 13 kunci rahasia. Disimpan sebagai Jenkins Secret file credential.\n' > work/permata-secrets.env
grep -E "^export ($SECRETS)=" .env.permata >> work/permata-secrets.env
chmod 600 work/permata-secrets.env
diff <(grep '^export' .env.permata | sort) <(cat <(grep '^export' values/permata-config.env) <(grep '^export' work/permata-secrets.env) | sort)
# ekspektasi: diff tanpa keluaran, artinya config + rahasia = .env.permata
```

## 0.2 Sumber aset dan unduhan

```bash
# di host dengan internet; hasil di work/download/
mkdir -p work/download/{images,charts,manifests,plugins,tools}
# ekspektasi: lima direktori unduhan dibuat
```

```bash
# daftar image: assets/images.txt
skopeo copy --all docker://docker.io/confluentinc/cp-server:8.3.2 dir:work/download/images/confluentinc-cp-server-8.3.2
# ekspektasi: direktori image dibuat di work/download/images
```

```bash
curl -L -o work/download/charts/cert-manager-v1.21.2.tgz https://charts.jetstack.io/charts/cert-manager-v1.21.2.tgz
curl -L -o work/download/charts/traefik-41.7.1.tgz https://traefik.github.io/charts/traefik/traefik-41.7.1.tgz
curl -L -o work/download/charts/jenkins-5.9.66.tgz https://github.com/jenkinsci/helm-charts/releases/download/jenkins-5.9.66/jenkins-5.9.66.tgz
curl -L -o work/download/charts/confluent-for-kubernetes-0.1718.99.tgz https://packages.confluent.io/helm/confluent-for-kubernetes-0.1718.99.tgz
# ekspektasi: empat file tgz ada di work/download/charts
```

```bash
curl -L -o work/download/manifests/calico-v3.33.0.yaml https://raw.githubusercontent.com/projectcalico/calico/v3.33.0/manifests/calico.yaml
curl -L -o work/download/manifests/local-path-storage.yaml https://raw.githubusercontent.com/rancher/local-path-provisioner/v0.0.37/deploy/local-path-storage.yaml
# ekspektasi: lima file yaml ada di work/download/manifests
```

| Connector | Versi | Minimum CP 8.3 |
|---|---|---|
| Syslog Source | 1.5.19 | 1.5.16 |
| HTTP Source | 1.0.7 | 1.0.5 |
| Splunk Sink | 2.3.0 | 2.2.6 |
| Spool Dir | 2.0.72 | 2.0.71 |
| Amazon S3 Sink | 12.1.16 | 12.1.5 |
| JDBC | 10.9.10 | 10.9.3 |
| Datagen | 0.7.4 | tidak di tabel, connector komunitas |

```bash
# versi connector minimal sesuai CP 8.3
# rujukan: https://docs.confluent.io/platform/8.3/connect/supported-connector-version.html
curl -fsSL -o work/download/plugins/confluentinc-kafka-connect-syslog-1.5.19.zip https://hub-downloads.confluent.io/api/plugins/confluentinc/kafka-connect-syslog/versions/1.5.19/confluentinc-kafka-connect-syslog-1.5.19.zip
curl -fsSL -o work/download/plugins/confluentinc-kafka-connect-http-source-1.0.7.zip https://hub-downloads.confluent.io/api/plugins/confluentinc/kafka-connect-http-source/versions/1.0.7/confluentinc-kafka-connect-http-source-1.0.7.zip
curl -fsSL -o work/download/plugins/splunk-kafka-connect-splunk-2.3.0.zip https://hub-downloads.confluent.io/api/plugins/splunk/kafka-connect-splunk/versions/2.3.0/splunk-kafka-connect-splunk-2.3.0.zip
curl -fsSL -o work/download/plugins/confluentinc-kafka-connect-spooldir-2.0.72.zip https://hub-downloads.confluent.io/api/plugins/confluentinc/kafka-connect-spooldir/versions/2.0.72/confluentinc-kafka-connect-spooldir-2.0.72.zip
curl -fsSL -o work/download/plugins/confluentinc-kafka-connect-s3-12.1.16.zip https://hub-downloads.confluent.io/api/plugins/confluentinc/kafka-connect-s3/versions/12.1.16/confluentinc-kafka-connect-s3-12.1.16.zip
curl -fsSL -o work/download/plugins/confluentinc-kafka-connect-jdbc-10.9.10.zip https://hub-downloads.confluent.io/api/plugins/confluentinc/kafka-connect-jdbc/versions/10.9.10/confluentinc-kafka-connect-jdbc-10.9.10.zip
curl -fsSL -o work/download/plugins/confluentinc-kafka-connect-datagen-0.7.4.zip https://hub-downloads.confluent.io/api/plugins/confluentinc/kafka-connect-datagen/versions/0.7.4/confluentinc-kafka-connect-datagen-0.7.4.zip
ls work/download/plugins/*.zip | wc -l
# ekspektasi: 7 file zip ada di work/download/plugins
```

```bash
cd work/download/plugins
sha256sum -c /home/cflt_adm/projects/confluent-permata/assets/plugins/SHA256SUMS-connectors.txt
# ekspektasi: tujuh baris OK
```

```bash
curl -L -o work/download/tools/helm-v4.3.0-linux-amd64.tar.gz https://get.helm.sh/helm-v4.3.0-linux-amd64.tar.gz
curl -L -o work/download/tools/helm-v3.22.1-linux-amd64.tar.gz https://get.helm.sh/helm-v3.22.1-linux-amd64.tar.gz
curl -L -o work/download/tools/kubectl-v1.37.1 https://dl.k8s.io/release/v1.37.1/bin/linux/amd64/kubectl
chmod 0755 work/download/tools/kubectl-v1.37.1
# ekspektasi: dua helm tarball dan kubectl binary ada
```

```bash
sudo dnf download --destdir work/download/rpm --repofrompath=k8s137,https://pkgs.k8s.io/core:/stable:/v1.37/rpm/ --repo=k8s137 kubeadm-1.37.1-150500.1.1 kubelet-1.37.1-150500.1.1 kubectl-1.37.1-150500.1.1 cri-tools-1.37.0-150500.1.1 kubernetes-cni-1.9.1-150500.1.1
sudo dnf download --destdir work/download/rpm containerd.io-2.4.1-2.el9
ls work/download/rpm/*.x86_64.rpm
# ekspektasi: RPM kubeadm, kubelet, kubectl, cri-tools, kubernetes-cni, containerd ada
```

## 0.3 Transfer aset ke Nexus dan lb-svr

```bash
# salin per image sesuai daftar
cd /home/cflt_adm/projects/confluent-permata
. ./.env.permata
skopeo copy --all --dest-creds "admin:${REGISTRY_PASS}" --dest-tls-verify=false dir:work/download/images/confluentinc-cp-server-8.3.2 docker://lb-svr.playground.id:8082/confluentinc/cp-server:8.3.2
# ekspektasi: image cp-server muncul di Nexus
```

```bash
skopeo copy --all --src-creds "admin:${REGISTRY_PASS}" --dest-creds "admin:${REGISTRY_PASS}" --src-tls-verify=false --dest-tls-verify=false docker://lb-svr.playground.id:8082/registry.k8s.io/coredns/coredns:v1.14.6 docker://lb-svr.playground.id:8082/registry.k8s.io/coredns:v1.14.6
# ekspektasi: alias coredns untuk kubeadm tersedia
```

```bash
# image observer disiapkan, observer tidak dipasang di CR
cd /home/cflt_adm/projects/confluent-permata
. ./.env.permata
skopeo copy --all --dest-creds "${REGISTRY_USER}:${REGISTRY_PASS}" --dest-tls-verify=false \
  docker://docker.io/confluentinc/confluent-observer-container:3.3.1 \
  "docker://${REGISTRY}/confluentinc/confluent-observer-container:3.3.1"
curl -sk -u "${REGISTRY_USER}:${REGISTRY_PASS}" -o /dev/null -w 'observer=%{http_code}\n' \
  "https://${REGISTRY}/v2/confluentinc/confluent-observer-container/manifests/3.3.1"
# ekspektasi: observer=200
```

```bash
# prefix registry dipertahankan agar path Nexus sama dengan manifest
cd /home/cflt_adm/projects/confluent-permata
for IMG in $(grep -E '^docker.io/(rancher/local-path-provisioner|library/busybox)' assets/images.txt); do
  skopeo copy --all --retry-times 5 --dest-creds "admin:${REGISTRY_PASS}" --dest-tls-verify=false \
    "docker://${IMG}" "docker://lb-svr.playground.id:8082/${IMG}" || exit 1
done
# ekspektasi: image local-path dan busybox tersalin tanpa error
```

```bash
cp work/download/charts/*.tgz assets/charts/
cp work/download/manifests/calico-v3.33.0.yaml assets/manifests/calico-v3.33.0.yaml
cp work/download/manifests/local-path-storage.yaml assets/manifests/local-path-storage.yaml
cp work/download/plugins/*.zip assets/plugins/
cp work/download/tools/helm-v4.3.0-linux-amd64.tar.gz assets/tools/
mkdir -p assets/tools/helm3
tar xzf work/download/tools/helm-v3.22.1-linux-amd64.tar.gz -C work/download/tools
cp work/download/tools/linux-amd64/helm assets/tools/helm3/helm
chmod 0755 assets/tools/helm3/helm
cp work/download/tools/kubectl-v1.37.1 /usr/local/bin/kubectl
chmod 0755 /usr/local/bin/kubectl
# ekspektasi: aset ada di assets, helm3 ada di assets/tools/helm3/helm, kubectl dapat dijalankan
```

## 0.4 Verifikasi aset

```bash
cd /home/cflt_adm/projects/confluent-permata
. ./.env.permata
skopeo inspect --tls-verify=false --creds "admin:${REGISTRY_PASS}" docker://lb-svr.playground.id:8082/confluentinc/cp-server:8.3.2 | head -n 5
skopeo inspect --tls-verify=false --creds "admin:${REGISTRY_PASS}" docker://lb-svr.playground.id:8082/confluentinc/cp-enterprise-control-center-next-gen:2.6.1 | head -n 5
skopeo inspect --tls-verify=false --creds "admin:${REGISTRY_PASS}" docker://lb-svr.playground.id:8082/jenkins/inbound-agent:cflt-tools-2 | head -n 5
# ekspektasi: ketiga inspect menampilkan nama image, tanpa error autentikasi
```

```bash
ls assets/charts/cert-manager-*.tgz
ls assets/charts/traefik-*.tgz
ls assets/charts/jenkins-*.tgz
ls assets/charts/confluent-for-kubernetes-*.tgz
ls assets/plugins/*.zip
# ekspektasi: semua file chart dan plugin tercetak
```

## 0.5 Prasyarat host

```bash
# host operator
for T in git ssh curl rsync python3 jq envsubst openssl tar unzip podman skopeo kubectl helm base64; do
  command -v "${T}" || { echo "GAGAL: ${T} tidak ada"; exit 1; }
done
# ekspektasi: semua path tool tercetak
```

## 0.6 Verifikasi .env.permata

```bash
# python3, jq, curl dipakai sebelum section ini
# pasang saat section yang membutuhkan
cd /home/cflt_adm/projects/confluent-permata
test -s .env.permata && echo "ENV-ADA"
bash -n .env.permata && echo "ENV-SYNTAX-OK"
MISSING=""
for K in LDAP_SEARCH_USER LDAP_SEARCH_PASSWORD MDS_ADMIN_USER MDS_ADMIN_PASS \
         KAFKA_PASS SR_CLIENT_PASS CONNECT_CLIENT_PASS KSQL_CLIENT_PASS C3_CLIENT_PASS \
         REGISTRY_USER REGISTRY_PASS NEXUS_USER NEXUS_PASS JENKINS_ADMIN_USER \
         JENKINS_ADMIN_PASS TRAEFIK_DASHBOARD_USER TRAEFIK_DASHBOARD_PASS \
         GRAFANA_ADMIN_USER GRAFANA_ADMIN_PASS PLATFORM_ADMINS CHECK_ACCEPTED \
         MONITORING_NAMESPACE; do
  grep -q "^export ${K}=..*" .env.permata || MISSING="${MISSING} ${K}"
done
[ -z "${MISSING}" ] || { echo "GAGAL: kunci kosong atau hilang:${MISSING}"; exit 1; }
grep -qE '^export .*(<ISI-DI-SINI>|<PASSWORD-)' .env.permata && { echo "GAGAL: placeholder"; exit 1; }
echo "ENV-KUNCI-OK"
# ekspektasi: ENV-ADA, ENV-SYNTAX-OK, dan ENV-KUNCI-OK
```

```bash
# LDAP harus hidup sebelum deploy
# MDS bind LDAP saat startup; AD mati membuat SR/Connect/ksqlDB/C3 401
cd /home/cflt_adm/projects/confluent-permata
. ./.env.permata
timeout 5 bash -c "</dev/tcp/${LDAP_HOST}/${LDAP_PORT}" && echo "LDAP-REACHABLE"
# ekspektasi: LDAP-REACHABLE, tanpa No route to host atau timeout
```

## 0.7 Siapkan direktori kerja

```bash
cd /home/cflt_adm/projects/confluent-permata
mkdir -p certs
mkdir -p work/download/images
mkdir -p work/download/charts
mkdir -p work/download/manifests
mkdir -p work/download/plugins
mkdir -p work/download/tools
mkdir -p work/yaml
mkdir -p work/values
mkdir -p work/logs
mkdir -p work/plugins-stage
mkdir -p work/agent-build
# ekspektasi: seluruh direktori kerja dibuat
```

```bash
cd /home/cflt_adm/projects/confluent-permata
ls jenkins/Jenkinsfile-confluent-permata-deploy
ls jenkins/Jenkinsfile-confluent-permata-teardown
ls jenkins/Jenkinsfile-confluent-permata-akses-testing
ls jenkins/Jenkinsfile-confluent-pre-deployment-checklist
ls jenkins/Jenkinsfile-infra-permata-deploy
ls jenkins/Jenkinsfile-infra-permata-teardown
ls crs/kafka-kraft.yaml
ls assets/charts/cert-manager-v1.21.2.tgz
# ekspektasi: semua file project utama ada
```

```bash
cd /home/cflt_adm/projects/confluent-permata
test -d jenkins
test -d crs
test -d assets
test -d scripts
test -d values
test -d tests
# ekspektasi: semua direktori project ada
```

## 0.8 OS prep semua node

```bash
# di setiap node: cp-k8s-01 sampai cp-k8s-06
sudo dnf install -y gdisk
sudo swapoff -a
sudo sed -i '/[[:space:]]swap[[:space:]]/s/^/#/' /etc/fstab
sudo setenforce 0
sudo sed -i 's/^SELINUX=.*/SELINUX=permissive/' /etc/selinux/config
# ekspektasi: gdisk terpasang, swap nonaktif, SELinux permissive
```

```bash
sudo tee /etc/modules-load.d/k8s.conf > /dev/null <<'EOF'
overlay
br_netfilter
EOF
sudo modprobe bridge
sudo modprobe overlay
sudo modprobe br_netfilter
sudo tee /etc/sysctl.d/k8s.conf > /dev/null <<'EOF'
net.bridge.bridge-nf-call-iptables=1
net.bridge.bridge-nf-call-ip6tables=1
net.ipv4.ip_forward=1
EOF
sudo sysctl --system
# ekspektasi: module dan sysctl aktif
```

```bash
sudo firewall-cmd --permanent --zone=trusted --add-source=10.244.0.0/16
sudo firewall-cmd --permanent --zone=trusted --add-source=10.96.0.0/12
sudo firewall-cmd --permanent --zone=trusted --add-source=10.42.0.0/16
sudo firewall-cmd --permanent --zone=trusted --add-source=192.168.0.0/24
sudo firewall-cmd --reload
# ekspektasi: empat CIDR masuk zone trusted
```

```bash
swapon --show
getenforce
grep '^SELINUX=' /etc/selinux/config
lsmod | grep -E '^(overlay|br_netfilter)'
sysctl -n net.bridge.bridge-nf-call-iptables net.bridge.bridge-nf-call-ip6tables net.ipv4.ip_forward
sudo firewall-cmd --zone=trusted --list-sources
# ekspektasi: swap kosong, Permissive, dua module, 1 1 1, empat CIDR
```

## 0.9 Sebar RPM ke semua node

```bash
# di cp-k8s-01
cd /home/cflt_adm/projects/confluent-permata
cp work/download/rpm/*.x86_64.rpm /home/cflt_adm/projects/confluent/playground-root-ca.pem /tmp/
for n in 02 03 04 05 06; do
  scp work/download/rpm/*.x86_64.rpm /home/cflt_adm/projects/confluent/playground-root-ca.pem cp-k8s-$n.playground.id:/tmp/
done
# ekspektasi: enam node punya enam RPM dan CA di /tmp
```

## 0.10 Pasang paket Kubernetes di semua node

```bash
# di setiap node: cp-k8s-01 sampai cp-k8s-06
sudo dnf install -y /tmp/kubelet-1.37.1-150500.1.1.x86_64.rpm /tmp/kubeadm-1.37.1-150500.1.1.x86_64.rpm /tmp/kubectl-1.37.1-150500.1.1.x86_64.rpm /tmp/cri-tools-1.37.0-150500.1.1.x86_64.rpm /tmp/kubernetes-cni-1.9.1-150500.1.1.x86_64.rpm
kubeadm version -o short
# ekspektasi: kubeadm v1.37.1
```

## 0.11 containerd dan registry Nexus

```bash
# di semua node
sudo dnf install -y /tmp/containerd.io-2.4.1-2.el9.x86_64.rpm
sudo mkdir -p /etc/containerd
sudo containerd config default | sudo tee /etc/containerd/config.toml > /dev/null
sudo python3 -c "p='/etc/containerd/config.toml'; s=open(p).read().replace(\"config_path = ''\", \"config_path = '/etc/containerd/certs.d'\"); open(p,'w').write(s)"
sudo python3 -c "p='/etc/containerd/config.toml'; s=open(p).read().replace('SystemdCgroup = false','SystemdCgroup = true'); open(p,'w').write(s)"
sudo python3 -c "p='/etc/containerd/config.toml'; s=open(p).read().replace(\"sandbox = 'registry.k8s.io/pause:3.10.2'\", \"sandbox = 'lb-svr.playground.id:8082/registry.k8s.io/pause:3.10.2'\"); open(p,'w').write(s)"
sudo systemctl enable --now containerd
sudo systemctl restart containerd
# ekspektasi: containerd aktif dengan sandbox Nexus
```

```bash
sudo mkdir -p /etc/containerd/certs.d/lb-svr.playground.id:8082
sudo cp /tmp/playground-root-ca.pem /etc/containerd/certs.d/lb-svr.playground.id:8082/ca.crt
AUTH=$(printf 'admin:%s' "${REGISTRY_PASS}" | base64 -w0)
sudo tee /etc/containerd/certs.d/lb-svr.playground.id:8082/hosts.toml > /dev/null <<EOF
server = "https://lb-svr.playground.id:8082"
[host."https://lb-svr.playground.id:8082"]
  capabilities = ["pull", "resolve", "push"]
  ca = "/etc/containerd/certs.d/lb-svr.playground.id:8082/ca.crt"
  [host."https://lb-svr.playground.id:8082".header]
    Authorization = "Basic ${AUTH}"
EOF
sudo cat /etc/containerd/certs.d/lb-svr.playground.id:8082/hosts.toml
# ekspektasi: server HTTPS, ca, dan Authorization Basic terisi
```

## 0.12 kubeadm control plane

```bash
# di cp-k8s-01
sudo systemctl enable --now kubelet
kubeadm version -o short
# ekspektasi: kubeadm v1.37.1 dan kubelet aktif
```

```bash
sudo kubeadm init --kubernetes-version=v1.37.1 --image-repository=lb-svr.playground.id:8082/registry.k8s.io --pod-network-cidr=10.244.0.0/16 --service-cidr=10.96.0.0/12 --apiserver-advertise-address=192.168.0.80 --ignore-preflight-errors=all
# ekspektasi: Your Kubernetes control-plane has initialized successfully
```

```bash
mkdir -p /home/cflt_adm/.kube
sudo cp /etc/kubernetes/admin.conf /home/cflt_adm/.kube/config
sudo chown $(id -u):$(id -g) /home/cflt_adm/.kube/config
kubectl get nodes
# ekspektasi: cp-k8s-01 NotReady
```

```bash
sudo kubeadm token create --print-join-command
# ekspektasi: baris kubeadm join 192.168.0.80:6443 --token ... --discovery-token-ca-cert-hash ...
```

## 0.13 Join worker

1. `cp-k8s-02`
2. `cp-k8s-03`
3. `cp-k8s-04`
4. `cp-k8s-05`
5. `cp-k8s-06`

```bash
# jalankan perintah kubeadm join dari Section 0.12, satu per satu
sudo kubeadm join 192.168.0.80:6443 --token GANTI_TOKEN --discovery-token-ca-cert-hash sha256:GANTI_HASH
# ekspektasi: This node has joined the cluster
```

```bash
sudo systemctl enable kubelet
systemctl is-enabled kubelet
# ekspektasi: enabled
```

```bash
kubectl get nodes
# ekspektasi: enam node muncul, status NotReady sampai Calico dipasang
```

## 0.14 Calico

```bash
# di cp-k8s-01
kubectl create secret docker-registry confluent-registry -n kube-system --docker-server=lb-svr.playground.id:8082 --docker-username=admin --docker-password="${REGISTRY_PASS}" --dry-run=client -o yaml | kubectl apply -f -
# ekspektasi: pull-secret Nexus ada di kube-system
```

```bash
cd /home/cflt_adm/projects/confluent-permata
. ./.env.permata
sed -e "s|image: quay.io/|image: ${REGISTRY}/quay.io/|g" \
    -e "s|value: \"192.168.0.0/16\"|value: \"${POD_CIDR}\"|" \
    assets/manifests/calico-v3.33.0.yaml > /tmp/calico-rendered.yaml
kubectl apply -f /tmp/calico-rendered.yaml --dry-run=server
kubectl apply -f /tmp/calico-rendered.yaml
# ekspektasi: manifest Calico diterapkan dengan CIDR ${POD_CIDR}
```

```bash
kubectl -n kube-system patch daemonset calico-node -p '{"spec":{"template":{"spec":{"imagePullSecrets":[{"name":"confluent-registry"}]}}}}'
kubectl -n kube-system patch deployment calico-kube-controllers -p '{"spec":{"template":{"spec":{"imagePullSecrets":[{"name":"confluent-registry"}]}}}}'
# ekspektasi: kedua workload memakai pull-secret Nexus
```

```bash
kubectl -n kube-system rollout status daemonset/calico-node --timeout=600s
kubectl get nodes
kubectl get ippools.crd.projectcalico.org -o custom-columns=NAME:.metadata.name,CIDR:.spec.cidr
# ekspektasi: semua node Ready, IPPool ${POD_CIDR}
```

## 0.15 Helm dan verifikasi

```bash
# Helm 4 untuk chart infra; CFK 3.3.1 butuh Helm 3
# helm 3 staged di assets/tools/helm3/helm
tar xzf assets/tools/helm-v4.3.0-linux-amd64.tar.gz -C /home/cflt_adm
sudo mv /home/cflt_adm/linux-amd64/helm /usr/local/bin/helm
sudo chmod 0755 /usr/local/bin/helm
helm version --short
assets/tools/helm3/helm version --short
# ekspektasi: helm host versi 4, helm staged versi 3
```

## 0.16 Verifikasi cluster

```bash
kubectl get nodes
kubectl -n kube-system get daemonset calico-node
kubectl -n kube-system get deployment coredns
kubectl get ippools.crd.projectcalico.org -o custom-columns=NAME:.metadata.name,CIDR:.spec.cidr
# ekspektasi: enam node Ready, Calico dan CoreDNS Running, IPPool 10.244.0.0/16
```

---

# Section 1 Infra Dasar

Referensi:
- https://cert-manager.io/docs/installation/helm/
- https://github.com/rancher/local-path-provisioner
- https://doc.traefik.io/traefik/getting-started/install-traefik/

## 1.1 Namespace dan pull-secret Nexus

```bash
cd /home/cflt_adm/projects/confluent-permata
. ./.env.permata
kubectl create namespace confluent-permata --dry-run=client -o yaml | kubectl apply -f -
kubectl create namespace jenkins --dry-run=client -o yaml | kubectl apply -f -
kubectl create namespace traefik --dry-run=client -o yaml | kubectl apply -f -
kubectl create namespace cert-manager --dry-run=client -o yaml | kubectl apply -f -
kubectl create namespace local-path-storage --dry-run=client -o yaml | kubectl apply -f -
# ekspektasi: lima namespace dibuat atau sudah ada
```

```bash
kubectl create secret docker-registry confluent-registry -n confluent-permata --docker-server=lb-svr.playground.id:8082 --docker-username=admin --docker-password="${REGISTRY_PASS}" --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret docker-registry confluent-registry -n jenkins --docker-server=lb-svr.playground.id:8082 --docker-username=admin --docker-password="${REGISTRY_PASS}" --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret docker-registry confluent-registry -n traefik --docker-server=lb-svr.playground.id:8082 --docker-username=admin --docker-password="${REGISTRY_PASS}" --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret docker-registry confluent-registry -n cert-manager --docker-server=lb-svr.playground.id:8082 --docker-username=admin --docker-password="${REGISTRY_PASS}" --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret docker-registry confluent-registry -n local-path-storage --docker-server=lb-svr.playground.id:8082 --docker-username=admin --docker-password="${REGISTRY_PASS}" --dry-run=client -o yaml | kubectl apply -f -
# ekspektasi: secret confluent-registry ada di lima namespace
```

## 1.2 cert-manager

```bash
helm upgrade --install cert-manager assets/charts/cert-manager-v1.21.2.tgz --namespace cert-manager --set crds.enabled=true --set imageRegistry=lb-svr.playground.id:8082/quay.io --set global.imagePullSecrets[0].name=confluent-registry
# ekspektasi: release cert-manager deployed
```

```bash
kubectl -n cert-manager rollout status deployment/cert-manager --timeout=180s
kubectl -n cert-manager rollout status deployment/cert-manager-webhook --timeout=180s
# ekspektasi: kedua deployment ready
```

## 1.3 StorageClass local-path

```bash
cat > work/yaml/local-path-storage.yaml <<'EOF'
apiVersion: v1
kind: Namespace
metadata:
  name: local-path-storage

---
apiVersion: v1
kind: ServiceAccount
metadata:
  name: local-path-provisioner-service-account
  namespace: local-path-storage

---
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: local-path-provisioner-role
  namespace: local-path-storage
rules:
  - apiGroups: [""]
    resources: ["pods"]
    verbs: ["get", "list", "watch", "create", "patch", "update", "delete"]

---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRole
metadata:
  name: local-path-provisioner-role
rules:
  - apiGroups: [""]
    resources: ["nodes", "persistentvolumeclaims", "configmaps", "pods", "pods/log"]
    verbs: ["get", "list", "watch"]
  - apiGroups: [""]
    resources: ["persistentvolumes"]
    verbs: ["get", "list", "watch", "create", "patch", "update", "delete"]
  - apiGroups: [""]
    resources: ["events"]
    verbs: ["create", "patch"]
  - apiGroups: ["storage.k8s.io"]
    resources: ["storageclasses"]
    verbs: ["get", "list", "watch"]

---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: local-path-provisioner-bind
  namespace: local-path-storage
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: Role
  name: local-path-provisioner-role
subjects:
  - kind: ServiceAccount
    name: local-path-provisioner-service-account
    namespace: local-path-storage

---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: local-path-provisioner-bind
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: ClusterRole
  name: local-path-provisioner-role
subjects:
  - kind: ServiceAccount
    name: local-path-provisioner-service-account
    namespace: local-path-storage

---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: local-path-provisioner
  namespace: local-path-storage
spec:
  replicas: 1
  selector:
    matchLabels:
      app: local-path-provisioner
  template:
    metadata:
      labels:
        app: local-path-provisioner
    spec:
      serviceAccountName: local-path-provisioner-service-account
      imagePullSecrets:
        - name: confluent-registry
      containers:
        - name: local-path-provisioner
          image: lb-svr.playground.id:8082/rancher/local-path-provisioner:v0.0.37
          imagePullPolicy: IfNotPresent
          command:
            - local-path-provisioner
            - --debug
            - start
            - --config
            - /etc/config/config.json
          ports:
            - name: health
              containerPort: 8080
              protocol: TCP
          startupProbe:
            httpGet:
              path: /health
              port: health
            initialDelaySeconds: 5
            periodSeconds: 5
            failureThreshold: 12
          livenessProbe:
            httpGet:
              path: /health
              port: health
            initialDelaySeconds: 10
            periodSeconds: 10
          readinessProbe:
            httpGet:
              path: /ready
              port: health
            initialDelaySeconds: 5
            periodSeconds: 5
          volumeMounts:
            - name: config-volume
              mountPath: /etc/config/
          env:
            - name: POD_NAMESPACE
              valueFrom:
                fieldRef:
                  fieldPath: metadata.namespace
            - name: CONFIG_MOUNT_PATH
              value: /etc/config/
            - name: HEALTH_PORT
              value: "8080"
      volumes:
        - name: config-volume
          configMap:
            name: local-path-config

---
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: local-path
provisioner: rancher.io/local-path
volumeBindingMode: WaitForFirstConsumer
reclaimPolicy: Retain

---
kind: ConfigMap
apiVersion: v1
metadata:
  name: local-path-config
  namespace: local-path-storage
data:
  config.json: |-
    {
            "nodePathMap":[
            {
                    "node":"DEFAULT_PATH_FOR_NON_LISTED_NODES",
                    "paths":["/data/local-path-provisioner"]
            }
            ]
    }
  setup: |-
    #!/bin/sh
    set -eu
    mkdir -m 0777 -p "$VOL_DIR"
  teardown: |-
    #!/bin/sh
    set -eu
    rm -rf "$VOL_DIR"
  helperPod.yaml: |-
    apiVersion: v1
    kind: Pod
    metadata:
      name: helper-pod
    spec:
      priorityClassName: system-node-critical
      imagePullSecrets:
        - name: confluent-registry
      tolerations:
        - key: node.kubernetes.io/disk-pressure
          operator: Exists
          effect: NoSchedule
      containers:
      - name: helper-pod
        image: lb-svr.playground.id:8082/busybox:1.37.0
        imagePullPolicy: IfNotPresent
EOF
kubectl apply -f work/yaml/local-path-storage.yaml --dry-run=server
kubectl apply -f work/yaml/local-path-storage.yaml
# ekspektasi: manifest local-path diterapkan
```

```bash
kubectl -n local-path-storage rollout status deployment/local-path-provisioner --timeout=180s
kubectl get storageclass local-path -o jsonpath='{.reclaimPolicy} {.volumeBindingMode}{"\n"}'
# ekspektasi: Retain WaitForFirstConsumer
```

## 1.4 Traefik

```bash
cat > work/values/traefik-values.yaml <<'EOF'
# Values Traefik: ingress produksi, tanpa port kustom, offline registry.
# Values manual, nilai sudah hardcode.
deployment:
  kind: Deployment
  replicas: 2
  imagePullSecrets:
    - name: confluent-registry
  topologySpreadConstraints:
    - maxSkew: 1
      topologyKey: kubernetes.io/hostname
      whenUnsatisfiable: ScheduleAnyway
      labelSelector:
        matchLabels:
          app.kubernetes.io/name: traefik

image:
  repository: traefik
  tag: v3.7.13
  pullPolicy: Always

service:
  enabled: true
  single: true
  spec:
    type: ClusterIP
    externalIPs:
      - 192.168.0.80

ports:
  web:
    port: 8000
    exposedPort: 80
    protocol: TCP
    expose:
      default: true
    http:
      redirections:
        entryPoint:
          to: websecure
          scheme: https
          permanent: true
  websecure:
    port: 8443
    exposedPort: 443
    protocol: TCP
    expose:
      default: true
    http:
      tls:
        enabled: true
  metrics:
    port: 9100
    expose:
      default: false

api:
  dashboard: true
  insecure: false

ingressRoute:
  dashboard:
    enabled: true
    matchRule: Host(`traefik.permata.playground.id`)
    entryPoints:
      - websecure
    middlewares:
      - name: traefik-dashboard-auth
        namespace: traefik
    tls:
      secretName: traefik-tls

providers:
  kubernetesCRD:
    enabled: true
    allowCrossNamespace: true
  kubernetesIngress:
    enabled: true

log:
  level: INFO

accessLog:
  enabled: true
  format: json
  fields:
    headers:
      defaultMode: drop

metrics:
  prometheus:
    entryPoint: metrics
    addServicesLabels: true

tlsOptions:
  default:
    minVersion: VersionTLS12

tlsStore:
  default:
    defaultCertificate:
      secretName: traefik-tls

extraObjects:
  - apiVersion: traefik.io/v1alpha1
    kind: Middleware
    metadata:
      name: traefik-dashboard-auth
      namespace: traefik
    spec:
      basicAuth:
        secret: traefik-dashboard-auth
EOF
# ekspektasi: file work/values/traefik-values.yaml dibuat
```

```bash
helm upgrade --install traefik assets/charts/traefik-41.7.1.tgz --namespace traefik --set image.registry=lb-svr.playground.id:8082 -f work/values/traefik-values.yaml
# ekspektasi: release traefik deployed
```

```bash
kubectl -n traefik rollout status deployment/traefik --timeout=180s
kubectl -n traefik get svc traefik -o jsonpath='{.spec.externalIPs[0]} {.spec.ports[*].port}{"\n"}'
# ekspektasi: 192.168.0.80 80 443
```

---

# Section 2 Sertifikat dan Secret

Referensi:
- https://kubernetes.io/docs/concepts/configuration/secret/#tls-secrets
- https://docs.confluent.io/operator/3.3/co-network-encryption.html

## 2.1 Root CA

```bash
cp /home/cflt_adm/confluent/confluent-certs/rootca.crt /home/cflt_adm/projects/confluent-permata/certs/rootca.crt
cp /home/cflt_adm/confluent/confluent-certs/rootca.key /home/cflt_adm/projects/confluent-permata/certs/rootca.key
chmod 600 /home/cflt_adm/projects/confluent-permata/certs/rootca.crt /home/cflt_adm/projects/confluent-permata/certs/rootca.key
# ekspektasi: rootca.crt dan rootca.key ada, mode 600
```

## 2.2 Sertifikat komponen

```bash
# wajib: ekstensi X.509 serverAuth dan clientAuth untuk mTLS
# jangan buat sertifikat manual dengan openssl req
cd /home/cflt_adm/projects/confluent-permata
bash scripts/create-certs.sh
if ! openssl x509 -in certs/kafka.crt -noout -text | grep -q 'TLS Web Client Authentication'; then
  FORCE=1 bash scripts/create-certs.sh
fi
openssl x509 -in certs/kafka.crt -noout -text | grep -A1 'Extended Key Usage'
# ekspektasi: TLS Web Server Authentication, TLS Web Client Authentication
```

```bash
cd /home/cflt_adm/projects/confluent-permata
for C in kafka kraftcontroller schemaregistry connect ksqldb controlcenter prometheus alertmanager traefik-wildcard; do
  openssl x509 -in "certs/${C}.crt" -noout -checkend 864000 >/dev/null && echo "${C}: OK"
done
# ekspektasi: semua sertifikat valid minimal 10 hari
```

## 2.3 Secret Confluent

```bash
cd /home/cflt_adm/projects/confluent-permata
kubectl create secret generic credential -n confluent-permata --from-literal=ldap.txt="username=CN=svc-cflt-mds,OU=ServicePrincipal,OU=Confluent,DC=playground,DC=id"$'\n'"password=${LDAP_SEARCH_PASSWORD}" --from-literal=plain.txt="username=svc-cflt-kafka"$'\n'"password=${KAFKA_PASS}" --from-literal=plain-interbroker.txt="username=svc-cflt-kafka"$'\n'"password=${KAFKA_PASS}" --from-literal=kafka-server-listener-replication-plain-interbroker.txt="username=svc-cflt-kafka"$'\n'"password=${KAFKA_PASS}" --from-literal=plain-users.json="{\"svc-cflt-kafka\":\"${KAFKA_PASS}\"}" --dry-run=client -o yaml | kubectl apply -f -
# ekspektasi: secret credential dibuat
```

```bash
kubectl create secret generic c3-ldap -n confluent-permata --from-literal=ldap.txt="username=CN=svc-cflt-mds,OU=ServicePrincipal,OU=Confluent,DC=playground,DC=id"$'\n'"password=${LDAP_SEARCH_PASSWORD}" --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret generic credential-plain -n confluent-permata --from-literal=plain-users.json="{\"svc-cflt-kafka\":\"${KAFKA_PASS}\"}" --from-literal=plain.txt="username=svc-cflt-kafka"$'\n'"password=${KAFKA_PASS}" --from-literal=plain-interbroker.txt="username=svc-cflt-kafka"$'\n'"password=${KAFKA_PASS}" --from-literal=plain-jaas.conf="sasl.jaas.config=org.apache.kafka.common.security.plain.PlainLoginModule required username=\"svc-cflt-kafka\" password=\"${KAFKA_PASS}\" user_svc-cflt-kafka=\"${KAFKA_PASS}\";" --from-literal=kafka-server-listener-internal-plain-metrics.txt="username=svc-cflt-kafka"$'\n'"password=${KAFKA_PASS}" --dry-run=client -o yaml | kubectl apply -f -
# ekspektasi: secret c3-ldap dan credential-plain dibuat
```

```bash
kubectl create secret generic mds-client -n confluent-permata --from-literal=bearer.txt="username=svc-cflt-kafka"$'\n'"password=${KAFKA_PASS}" --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret generic rest-credential -n confluent-permata --from-literal=bearer.txt="username=svc-cflt-mds"$'\n'"password=${LDAP_SEARCH_PASSWORD}" --from-literal=basic.txt="username=svc-cflt-mds"$'\n'"password=${LDAP_SEARCH_PASSWORD}" --dry-run=client -o yaml | kubectl apply -f -
# ekspektasi: secret mds-client dan rest-credential dibuat
```

```bash
cd /home/cflt_adm/projects/confluent-permata
openssl genrsa -out certs/mds-token.key 2048
openssl rsa -in certs/mds-token.key -pubout -out certs/mds-token.pub
kubectl create secret generic mds-token -n confluent-permata --from-file=mdsPublicKey.pem=certs/mds-token.pub --from-file=mdsTokenKeyPair.pem=certs/mds-token.key --dry-run=client -o yaml | kubectl apply -f -
# ekspektasi: secret mds-token dibuat
```

```bash
kubectl create secret generic client-kafka -n confluent-permata --from-literal=username=svc-cflt-mds --from-literal=password="${MDS_ADMIN_PASS}" --from-literal=bearer.txt="username=svc-cflt-mds"$'\n'"password=${MDS_ADMIN_PASS}" --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret generic client-sr -n confluent-permata --from-literal=username=svc-cflt-sr --from-literal=password="${SR_CLIENT_PASS}" --from-literal=bearer.txt="username=svc-cflt-sr"$'\n'"password=${SR_CLIENT_PASS}" --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret generic client-connect -n confluent-permata --from-literal=username=svc-cflt-connect --from-literal=password="${CONNECT_CLIENT_PASS}" --from-literal=bearer.txt="username=svc-cflt-connect"$'\n'"password=${CONNECT_CLIENT_PASS}" --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret generic client-ksql -n confluent-permata --from-literal=username=svc-cflt-ksql --from-literal=password="${KSQL_CLIENT_PASS}" --from-literal=bearer.txt="username=svc-cflt-ksql"$'\n'"password=${KSQL_CLIENT_PASS}" --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret generic client-c3 -n confluent-permata --from-literal=username=svc-cflt-c3 --from-literal=password="${C3_CLIENT_PASS}" --from-literal=bearer.txt="username=svc-cflt-c3"$'\n'"password=${C3_CLIENT_PASS}" --dry-run=client -o yaml | kubectl apply -f -
# ekspektasi: lima secret client-* dibuat
```

```bash
kubectl create secret generic plain-sr -n confluent-permata --from-literal=plain.txt="username=svc-cflt-sr"$'\n'"password=${SR_CLIENT_PASS}" --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret generic plain-connect -n confluent-permata --from-literal=plain.txt="username=svc-cflt-connect"$'\n'"password=${CONNECT_CLIENT_PASS}" --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret generic plain-ksql -n confluent-permata --from-literal=plain.txt="username=svc-cflt-ksql"$'\n'"password=${KSQL_CLIENT_PASS}" --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret generic plain-c3 -n confluent-permata --from-literal=plain.txt="username=svc-cflt-c3"$'\n'"password=${C3_CLIENT_PASS}" --dry-run=client -o yaml | kubectl apply -f -
# ekspektasi: empat secret plain-* dibuat
```

```bash
kubectl create secret generic mds-client-kafka -n confluent-permata --from-literal=username=svc-cflt-kafka --from-literal=password="${KAFKA_PASS}" --from-literal=bearer.txt="username=svc-cflt-kafka"$'\n'"password=${KAFKA_PASS}" --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret generic mds-client-sr -n confluent-permata --from-literal=username=svc-cflt-sr --from-literal=password="${SR_CLIENT_PASS}" --from-literal=bearer.txt="username=svc-cflt-sr"$'\n'"password=${SR_CLIENT_PASS}" --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret generic mds-client-connect -n confluent-permata --from-literal=username=svc-cflt-connect --from-literal=password="${CONNECT_CLIENT_PASS}" --from-literal=bearer.txt="username=svc-cflt-connect"$'\n'"password=${CONNECT_CLIENT_PASS}" --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret generic mds-client-ksql -n confluent-permata --from-literal=username=svc-cflt-ksql --from-literal=password="${KSQL_CLIENT_PASS}" --from-literal=bearer.txt="username=svc-cflt-ksql"$'\n'"password=${KSQL_CLIENT_PASS}" --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret generic mds-client-c3 -n confluent-permata --from-literal=username=svc-cflt-c3 --from-literal=password="${C3_CLIENT_PASS}" --from-literal=bearer.txt="username=svc-cflt-c3"$'\n'"password=${C3_CLIENT_PASS}" --dry-run=client -o yaml | kubectl apply -f -
# ekspektasi: lima secret mds-client-* dibuat
```

```bash
cd /home/cflt_adm/projects/confluent-permata
kubectl create secret generic kafka-tls -n confluent-permata --from-file=fullchain.pem=certs/kafka.crt --from-file=cacerts.pem=certs/rootca.crt --from-file=privkey.pem=certs/kafka.key --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret generic kraftcontroller-tls -n confluent-permata --from-file=fullchain.pem=certs/kraftcontroller.crt --from-file=cacerts.pem=certs/rootca.crt --from-file=privkey.pem=certs/kraftcontroller.key --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret generic schemaregistry-tls -n confluent-permata --from-file=fullchain.pem=certs/schemaregistry.crt --from-file=cacerts.pem=certs/rootca.crt --from-file=privkey.pem=certs/schemaregistry.key --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret generic connect-tls -n confluent-permata --from-file=fullchain.pem=certs/connect.crt --from-file=cacerts.pem=certs/rootca.crt --from-file=privkey.pem=certs/connect.key --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret generic ksqldb-tls -n confluent-permata --from-file=fullchain.pem=certs/ksqldb.crt --from-file=cacerts.pem=certs/rootca.crt --from-file=privkey.pem=certs/ksqldb.key --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret generic controlcenter-tls -n confluent-permata --from-file=fullchain.pem=certs/controlcenter.crt --from-file=cacerts.pem=certs/rootca.crt --from-file=privkey.pem=certs/controlcenter.key --dry-run=client -o yaml | kubectl apply -f -
# ekspektasi: enam secret *-tls komponen dibuat
```

```bash
cd /home/cflt_adm/projects/confluent-permata
kubectl create secret generic prometheus-tls -n confluent-permata --from-file=fullchain.pem=certs/prometheus.crt --from-file=cacerts.pem=certs/rootca.crt --from-file=privkey.pem=certs/prometheus.key --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret generic alertmanager-tls -n confluent-permata --from-file=fullchain.pem=certs/alertmanager.crt --from-file=cacerts.pem=certs/rootca.crt --from-file=privkey.pem=certs/alertmanager.key --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret generic prometheus-client-tls -n confluent-permata --from-file=fullchain.pem=certs/prometheus-client.crt --from-file=cacerts.pem=certs/rootca.crt --from-file=privkey.pem=certs/prometheus-client.key --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret generic alertmanager-client-tls -n confluent-permata --from-file=fullchain.pem=certs/alertmanager-client.crt --from-file=cacerts.pem=certs/rootca.crt --from-file=privkey.pem=certs/alertmanager-client.key --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret generic rootca -n confluent-permata --from-file=ca.crt=certs/rootca.crt --dry-run=client -o yaml | kubectl apply -f -
# ekspektasi: secret TLS C3 dan rootca dibuat
```

```bash
cd /home/cflt_adm/projects/confluent-permata
kubectl create secret tls traefik-tls -n traefik --cert=certs/traefik-wildcard.crt --key=certs/traefik-wildcard.key --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret tls traefik-tls -n confluent-permata --cert=certs/traefik-wildcard.crt --key=certs/traefik-wildcard.key --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret tls traefik-tls -n jenkins --cert=certs/traefik-wildcard.crt --key=certs/traefik-wildcard.key --dry-run=client -o yaml | kubectl apply -f -
HASH=$(openssl passwd -apr1 "${TRAEFIK_DASHBOARD_PASS}")
kubectl create secret generic traefik-dashboard-auth -n traefik --from-literal=users="admin:${HASH}" --dry-run=client -o yaml | kubectl apply -f -
# ekspektasi: secret traefik-tls di tiga namespace dan traefik-dashboard-auth dibuat
```

---

# Section 3 Jenkins

Referensi:
- https://github.com/jenkinsci/helm-charts/blob/main/charts/jenkins/README.md
- https://plugins.jenkins.io/kubernetes/

## 3.0 Build image agent

```bash
cd /home/cflt_adm/projects/confluent-permata
mkdir -p work/agent-build
cp work/download/tools/kubectl-v1.37.1 work/agent-build/kubectl
cp /usr/bin/jq work/agent-build/jq
cp /usr/bin/envsubst work/agent-build/envsubst
cp /usr/bin/unzip work/agent-build/unzip
cp -L /usr/lib64/libjq.so.1 work/agent-build/libjq.so.1
cp -L /usr/lib64/libonig.so.5 work/agent-build/libonig.so.5
tar xzf assets/tools/helm-v4.3.0-linux-amd64.tar.gz -C work/agent-build
mv work/agent-build/linux-amd64/helm work/agent-build/helm
chmod 0755 work/agent-build/kubectl work/agent-build/helm work/agent-build/jq work/agent-build/envsubst work/agent-build/unzip
# ekspektasi: lima binary ada di work/agent-build
```

```bash
sudo podman login --tls-verify=false --username admin --password "${REGISTRY_PASS}" lb-svr.playground.id:8082
sudo podman build --tls-verify=false -t lb-svr.playground.id:8082/jenkins/inbound-agent:cflt-tools-2 -f assets/images/jenkins-agent/Dockerfile work/agent-build
sudo podman push --tls-verify=false lb-svr.playground.id:8082/jenkins/inbound-agent:cflt-tools-2
# ekspektasi: image cflt-tools-2 dibuild dan dipush
```

```bash
sudo podman run --rm --entrypoint kubectl lb-svr.playground.id:8082/jenkins/inbound-agent:cflt-tools-2 version --client
sudo podman run --rm --entrypoint helm lb-svr.playground.id:8082/jenkins/inbound-agent:cflt-tools-2 version --short
sudo podman run --rm --entrypoint jq lb-svr.playground.id:8082/jenkins/inbound-agent:cflt-tools-2 --version
# ekspektasi: kubectl, helm, dan jq merespons
```

## 3.1 PVC aset

```bash
cat > work/yaml/jenkins-project-pvc.yaml <<'EOF'
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: confluent-project
  namespace: jenkins
spec:
  accessModes:
    - ReadWriteOnce
  storageClassName: local-path
  resources:
    requests:
      storage: 5Gi
EOF
kubectl apply -f work/yaml/jenkins-project-pvc.yaml --dry-run=server
kubectl apply -f work/yaml/jenkins-project-pvc.yaml
# ekspektasi: PVC confluent-project dibuat
```

## 3.2 Values Jenkins

```bash
cat > work/values/jenkins-values.yaml <<EOF
# Values Jenkins untuk offline deployment.
# Values manual, nilai sudah hardcode.
global:
  imagePullSecrets:
    - name: confluent-registry

controller:
  installPlugins:
    - kubernetes:4557.ve746270f672f
    - workflow-aggregator:608.v67378e9d3db_1
    - git:5.10.1
    - git-client:6.5.0
    - configuration-as-code:2131.vb_a_13ed96f755
    - timestamper:1.28
    - ws-cleanup:0.46
  image:
    repository: jenkins/jenkins
    tag: 2.580.1-jdk21
    pullPolicy: Always
  serviceType: ClusterIP
  numExecutors: 0
  admin:
    username: admin
    password: $JENKINS_ADMIN_PASS
    createSecret: true
  jenkinsUrl: https://jenkins.permata.playground.id
  jenkinsUrlProtocol: https
  ingress:
    enabled: false
  resources:
    requests:
      cpu: 500m
      memory: 1Gi
    limits:
      cpu: "2"
      memory: 3Gi
  # PVC confluent-project RWO dipakai controller, agent, dan project-loader.
  # local-path menempel PVC ke satu node, jadi ketiganya dipin ke node yang sama.
  nodeSelector:
    kubernetes.io/hostname: cp-k8s-05.playground.id
  sidecars:
    configAutoReload:
      enabled: false
  imagePullSecretName: confluent-registry
  # securityRealm memakai default chart: user chart-admin-username dengan
  # password dari /run/secrets/additional. Password admin tidak masuk ConfigMap.
  JCasC:
    defaultConfig: true
    configScripts:
      # jobs: dibaca SeedJobConfigurator. JCasC adalah sumber kebenaran job;
      # scripts/setup-jenkins-jobs.sh hanya fallback manual.
      jobs: |
        jobs:
          - script: |
              pipelineJob('infra-permata-deploy') {
                description('Deploy infra dasar Permata')
                parameters {
                  stringParam('INFRA_CONFIRM', 'PLAN', 'PLAN cek aset dan status. APPLY pasang pull-secret, Calico, cert-manager, local-path, Traefik.')
                  stringParam('PROJECT_DIR', '/opt/confluent-permata', 'Lokasi aset di PVC Jenkins.')
                }
                logRotator {
                  numToKeep(20)
                  artifactNumToKeep(5)
                }
                configure { project ->
                  project / 'properties' / 'org.jenkinsci.plugins.workflow.job.properties.DisableConcurrentBuildsJobProperty' {
                    abortPrevious(false)
                  }
                }
                definition {
                  cpsScm {
                    scm {
                      git {
                        remote {
                          url('file:///opt/confluent-permata/pipeline-repo/confluent-permata.git')
                        }
                        branch('*/master')
                      }
                    }
                    scriptPath('jenkins/Jenkinsfile-infra-permata-deploy')
                    lightweight(true)
                  }
                }
              }
          - script: |
              pipelineJob('infra-permata-teardown') {
                description('Teardown infra dasar Permata')
                parameters {
                  stringParam('INFRA_TEARDOWN_CONFIRM', 'DRY-RUN', 'DRY-RUN snapshot. DELETE hapus Traefik dan cert-manager. local-path tetap. DELETE-CNI hapus Calico juga.')
                  stringParam('PROJECT_DIR', '/opt/confluent-permata', 'Lokasi aset di PVC Jenkins.')
                }
                logRotator {
                  numToKeep(20)
                  artifactNumToKeep(5)
                }
                configure { project ->
                  project / 'properties' / 'org.jenkinsci.plugins.workflow.job.properties.DisableConcurrentBuildsJobProperty' {
                    abortPrevious(false)
                  }
                }
                definition {
                  cpsScm {
                    scm {
                      git {
                        remote {
                          url('file:///opt/confluent-permata/pipeline-repo/confluent-permata.git')
                        }
                        branch('*/master')
                      }
                    }
                    scriptPath('jenkins/Jenkinsfile-infra-permata-teardown')
                    lightweight(true)
                  }
                }
              }
          - script: |
              pipelineJob('confluent-permata-deploy') {
                description('Deploy Confluent Permata')
                parameters {
                  stringParam('DEPLOY_CONFIRM', 'PLAN', 'PLAN validasi env, CR, dan aset. APPLY deploy operator, Kafka/KRaft, komponen, routing, functional test.')
                  stringParam('PROJECT_DIR', '/opt/confluent-permata', 'Lokasi aset di PVC Jenkins.')
                }
                logRotator {
                  numToKeep(20)
                  artifactNumToKeep(5)
                }
                configure { project ->
                  project / 'properties' / 'org.jenkinsci.plugins.workflow.job.properties.DisableConcurrentBuildsJobProperty' {
                    abortPrevious(false)
                  }
                }
                definition {
                  cpsScm {
                    scm {
                      git {
                        remote {
                          url('file:///opt/confluent-permata/pipeline-repo/confluent-permata.git')
                        }
                        branch('*/master')
                      }
                    }
                    scriptPath('jenkins/Jenkinsfile-confluent-permata-deploy')
                    lightweight(true)
                  }
                }
              }
          - script: |
              pipelineJob('confluent-permata-teardown') {
                description('Teardown Confluent Permata')
                parameters {
                  stringParam('TEARDOWN_CONFIRM', 'DRY-RUN', 'DRY-RUN snapshot. DELETE hapus Confluent, namespace, PVC, PV.')
                  stringParam('PROJECT_DIR', '/opt/confluent-permata', 'Lokasi aset di PVC Jenkins.')
                }
                logRotator {
                  numToKeep(20)
                  artifactNumToKeep(5)
                }
                configure { project ->
                  project / 'properties' / 'org.jenkinsci.plugins.workflow.job.properties.DisableConcurrentBuildsJobProperty' {
                    abortPrevious(false)
                  }
                }
                definition {
                  cpsScm {
                    scm {
                      git {
                        remote {
                          url('file:///opt/confluent-permata/pipeline-repo/confluent-permata.git')
                        }
                        branch('*/master')
                      }
                    }
                    scriptPath('jenkins/Jenkinsfile-confluent-permata-teardown')
                    lightweight(true)
                  }
                }
              }
          - script: |
              pipelineJob('confluent-permata-akses-testing') {
                description('Uji akses Confluent Permata')
                parameters {
                  stringParam('AKSES_CONFIRM', 'RUN', 'RUN uji akses read-only, tidak mengubah cluster.')
                  stringParam('PROJECT_DIR', '/opt/confluent-permata', 'Lokasi aset di PVC Jenkins.')
                }
                logRotator {
                  numToKeep(20)
                  artifactNumToKeep(5)
                }
                configure { project ->
                  project / 'properties' / 'org.jenkinsci.plugins.workflow.job.properties.DisableConcurrentBuildsJobProperty' {
                    abortPrevious(false)
                  }
                }
                definition {
                  cpsScm {
                    scm {
                      git {
                        remote {
                          url('file:///opt/confluent-permata/pipeline-repo/confluent-permata.git')
                        }
                        branch('*/master')
                      }
                    }
                    scriptPath('jenkins/Jenkinsfile-confluent-permata-akses-testing')
                    lightweight(true)
                  }
                }
              }
          - script: |
              pipelineJob('confluent-pre-deployment-checklist') {
                description('Cek kesiapan deploy CFK sesuai doc Confluent. Read-only, tanpa apply.')
                parameters {
                  stringParam('CHECK_MODE', 'REPORT', 'REPORT kumpulkan temuan. STRICT gagal bila ada CRITICAL atau MAJOR gagal.')
                  stringParam('PROJECT_DIR', '/opt/confluent-permata', 'Lokasi aset di PVC Jenkins.')
                }
                logRotator {
                  numToKeep(20)
                  artifactNumToKeep(5)
                }
                configure { project ->
                  project / 'properties' / 'org.jenkinsci.plugins.workflow.job.properties.DisableConcurrentBuildsJobProperty' {
                    abortPrevious(false)
                  }
                }
                definition {
                  cpsScm {
                    scm {
                      git {
                        remote {
                          url('file:///opt/confluent-permata/pipeline-repo/confluent-permata.git')
                        }
                        branch('*/master')
                      }
                    }
                    scriptPath('jenkins/Jenkinsfile-confluent-pre-deployment-checklist')
                    lightweight(true)
                  }
                }
              }

persistence:
  enabled: true
  size: 20Gi
  storageClass: local-path
  # Bare repo pipeline harus terbaca controller (checkout Jenkinsfile dari SCM).
  volumes:
    - name: project
      persistentVolumeClaim:
        claimName: confluent-project
  mounts:
    - name: project
      mountPath: /opt/confluent-permata
      readOnly: true

agent:
  enabled: true
  image:
    repository: jenkins/inbound-agent
    tag: cflt-tools-2
    pullPolicy: Always
  imagePullSecretName: confluent-registry
  customJenkinsLabels:
    - cflt-agent
  # Agent memakai SA jenkins; RBAC jenkins-admin sudah terikat ke SA ini.
  serviceAccount: jenkins
  # PVC aset project: chart, manifest, certs, scripts: dipasang di lokasi pipeline.
  yamlTemplate: |-
    apiVersion: v1
    kind: Pod
    spec:
      nodeSelector:
        kubernetes.io/hostname: cp-k8s-05.playground.id
      containers:
        - name: jnlp
          volumeMounts:
            - name: project
              mountPath: /opt/confluent-permata
      volumes:
        - name: project
          persistentVolumeClaim:
            claimName: confluent-project
EOF
# ekspektasi: file work/values/jenkins-values.yaml dibuat
```

Referensi:
- https://www.jenkins.io/doc/book/managing/casc/
- https://github.com/jenkinsci/configuration-as-code-plugin/blob/master/docs/features/seed-job.md
- https://plugins.jenkins.io/job-dsl/

## 3.3 Install Jenkins

```bash
# configScripts jadi ConfigMap jenkins lalu disalin ke casc_configs; ubah berarti restart
# password admin dari Secret, bukan ConfigMap; jobs memakai Job DSL pipelineJob + cpsScm
helm upgrade --install jenkins assets/charts/jenkins-5.9.66.tgz --namespace jenkins --set controller.image.registry=lb-svr.playground.id:8082 --set agent.image.registry=lb-svr.playground.id:8082 -f work/values/jenkins-values.yaml
# ekspektasi: release jenkins deployed
```

```bash
kubectl -n jenkins rollout status statefulset/jenkins --timeout=600s
kubectl -n jenkins get pods -o wide
# ekspektasi: jenkins-0 Running
```

```bash
kubectl -n jenkins exec jenkins-0 -- sh -c 'ls /var/jenkins_home/plugins | grep -qx job-dsl.jpi' || {
  echo "job-dsl belum ada, restart init agar plugin dipasang"
  kubectl -n jenkins delete pod jenkins-0 --ignore-not-found
  kubectl -n jenkins rollout status statefulset/jenkins --timeout=600s
}
# ekspektasi: job-dsl.jpi ada sebelum JCasC jobs dinilai
```

```bash
# JCasC gagal load membuat pod CrashLoop
# jalankan blok ini setelah setiap perubahan configScripts
if ! kubectl -n jenkins rollout status statefulset/jenkins --timeout=300s; then
  echo "GAGAL: JCasC tidak load, rollback release sebelumnya"
  helm rollback jenkins --namespace jenkins
  kubectl -n jenkins delete pod jenkins-0 --ignore-not-found
  kubectl -n jenkins rollout status statefulset/jenkins --timeout=300s
fi
kubectl -n jenkins logs jenkins-0 --tail=20 | grep -i "Configuration as Code" || true
# ekspektasi: rollout sukses, atau rollback sukses dan jenkins-0 Running
```

```bash
# job baru tertulis ke disk saat startup, belum masuk memori Jenkins
# tanpa restart kedua job tidak muncul di API
if ! kubectl -n jenkins exec jenkins-0 -c jenkins -- sh -c 'ls -d /var/jenkins_home/jobs/*' | grep -qx '/var/jenkins_home/jobs/confluent-pre-deployment-checklist'; then
  echo "GAGAL: job baru belum tertulis JCasC"
fi
kubectl -n jenkins delete pod jenkins-0 --ignore-not-found
kubectl -n jenkins rollout status statefulset/jenkins --timeout=600s
# ekspektasi: jenkins-0 Running
```

```bash
curl -sk -u "${JENKINS_ADMIN_USER}:${JENKINS_ADMIN_PASS}" -H "Host: jenkins.${DOMAIN}" \
  "https://${INGRESS_VIP}/api/json?tree=jobs%5Bname%5D" | jq -r '.jobs[].name' | sort
# ekspektasi: enam job termasuk confluent-pre-deployment-checklist
```

## 3.4 Route Jenkins

```bash
cat > work/yaml/jenkins-route.yaml <<'EOF'
apiVersion: traefik.io/v1alpha1
kind: IngressRoute
metadata:
  name: jenkins-http
  namespace: jenkins
spec:
  entryPoints:
    - websecure
  routes:
    - match: Host(`jenkins.permata.playground.id`)
      kind: Rule
      services:
        - name: jenkins
          namespace: jenkins
          port: 8080
  tls:
    secretName: traefik-tls
EOF
kubectl apply -f work/yaml/jenkins-route.yaml --dry-run=server
kubectl apply -f work/yaml/jenkins-route.yaml
# ekspektasi: IngressRoute jenkins-http dibuat
```

```bash
curl -sk -o /dev/null -w '%{http_code}\n' https://jenkins.permata.playground.id/
# ekspektasi: 200, 302, atau 403
```

## 3.5 Salin aset ke PVC

```bash
kubectl -n jenkins run project-loader --image=lb-svr.playground.id:8082/jenkins/inbound-agent:cflt-tools-2 --restart=Never --image-pull-policy=IfNotPresent --overrides='{"spec":{"nodeSelector":{"kubernetes.io/hostname":"cp-k8s-05.playground.id"},"securityContext":{"seccompProfile":{"type":"RuntimeDefault"}},"imagePullSecrets":[{"name":"confluent-registry"}],"containers":[{"name":"loader","image":"lb-svr.playground.id:8082/jenkins/inbound-agent:cflt-tools-2","command":["sleep","3600"],"securityContext":{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]}},"volumeMounts":[{"name":"project","mountPath":"/opt/confluent-permata"}]}],"volumes":[{"name":"project","persistentVolumeClaim":{"claimName":"confluent-project"}}]}}'
# ekspektasi: pod project-loader dibuat di cp-k8s-05, node yang sama dengan jenkins-0
```

```bash
kubectl -n jenkins wait --for=condition=Ready pod/project-loader --timeout=180s
# ekspektasi: project-loader Ready
```

```bash
cd /home/cflt_adm/projects/confluent-permata
tar czf - --exclude=__pycache__ assets certs crs docs jenkins runbook-confluent-v*.md scripts tests values | kubectl -n jenkins exec -i project-loader -- tar --no-same-owner --no-same-permissions -xzf - -C /opt/confluent-permata
# ekspektasi: aset project tersalin ke PVC, tanpa .env.permata
```

## 3.6 Buat bare repo manual

```bash
kubectl -n jenkins exec project-loader -- mkdir -p /opt/confluent-permata/pipeline-repo
kubectl -n jenkins exec project-loader -- git init --bare --initial-branch=master /opt/confluent-permata/pipeline-repo/confluent-permata.git
# ekspektasi: bare repo dibuat
```

```bash
kubectl -n jenkins exec project-loader -- mkdir -p /opt/confluent-permata/pipeline-work/jenkins
kubectl -n jenkins cp jenkins/Jenkinsfile-confluent-permata-deploy project-loader:/opt/confluent-permata/pipeline-work/jenkins/
kubectl -n jenkins cp jenkins/Jenkinsfile-confluent-permata-teardown project-loader:/opt/confluent-permata/pipeline-work/jenkins/
kubectl -n jenkins cp jenkins/Jenkinsfile-confluent-permata-akses-testing project-loader:/opt/confluent-permata/pipeline-work/jenkins/
kubectl -n jenkins cp jenkins/Jenkinsfile-confluent-pre-deployment-checklist project-loader:/opt/confluent-permata/pipeline-work/jenkins/
kubectl -n jenkins cp jenkins/Jenkinsfile-infra-permata-deploy project-loader:/opt/confluent-permata/pipeline-work/jenkins/
kubectl -n jenkins cp jenkins/Jenkinsfile-infra-permata-teardown project-loader:/opt/confluent-permata/pipeline-work/jenkins/
# ekspektasi: enam Jenkinsfile tersalin
```

```bash
kubectl -n jenkins exec project-loader -- git -C /opt/confluent-permata/pipeline-work init --initial-branch=master
kubectl -n jenkins exec project-loader -- git -C /opt/confluent-permata/pipeline-work config user.email pipeline@permata.local
kubectl -n jenkins exec project-loader -- git -C /opt/confluent-permata/pipeline-work config user.name Pipeline
kubectl -n jenkins exec project-loader -- git -C /opt/confluent-permata/pipeline-work add -A
kubectl -n jenkins exec project-loader -- git -C /opt/confluent-permata/pipeline-work commit -m "initial pipeline"
kubectl -n jenkins exec project-loader -- git -C /opt/confluent-permata/pipeline-work remote add origin /opt/confluent-permata/pipeline-repo/confluent-permata.git 2>/dev/null || true
kubectl -n jenkins exec project-loader -- git -C /opt/confluent-permata/pipeline-work push -f -u origin master
# ekspektasi: commit dan push berhasil
```

```bash
kubectl -n jenkins delete pod project-loader --ignore-not-found
# ekspektasi: pod project-loader dihapus, PVC bebas untuk agent
```

### 3.6.1 Daftarkan credential Jenkins

```bash
# jalankan setelah Jenkins dan route aktif
# memakai work/permata-secrets.env dari Section 0.1.2
cd /home/cflt_adm/projects/confluent-permata
. ./.env.permata
JURL="https://${INGRESS_VIP}"
JHOST="jenkins.${DOMAIN}"
curl -sk -o /dev/null -w 'jenkins=%{http_code}\n' -u "${JENKINS_ADMIN_USER}:${JENKINS_ADMIN_PASS}" \
  -H "Host: ${JHOST}" "${JURL}/api/json"
# ekspektasi: jenkins=200 sebelum credential didaftarkan
```

```bash
cd /home/cflt_adm/projects/confluent-permata
. ./.env.permata
[ -s work/permata-secrets.env ] || { echo "GAGAL: work/permata-secrets.env tidak ada"; exit 1; }
JURL="https://${INGRESS_VIP}"
JHOST="jenkins.${DOMAIN}"
rm -f /tmp/permata-jar.txt
CRUMB=$(curl -sk -c /tmp/permata-jar.txt -u "${JENKINS_ADMIN_USER}:${JENKINS_ADMIN_PASS}" -H "Host: ${JHOST}" "${JURL}/crumbIssuer/api/json" | jq -r '.crumb')
B64=$(base64 -w0 work/permata-secrets.env)
printf '<org.jenkinsci.plugins.plaincredentials.impl.FileCredentialsImpl><scope>GLOBAL</scope><id>permata-secrets-env</id><description>Rahasia Confluent Permata: 13 kunci</description><fileName>permata-secrets.env</fileName><secretBytes>%s</secretBytes></org.jenkinsci.plugins.plaincredentials.impl.FileCredentialsImpl>' "${B64}" > /tmp/permata-cred.xml
curl -sk -o /dev/null -w 'create=%{http_code}\n' -b /tmp/permata-jar.txt -u "${JENKINS_ADMIN_USER}:${JENKINS_ADMIN_PASS}" -H "Host: ${JHOST}" -H "Jenkins-Crumb: ${CRUMB}" -H 'Content-Type: application/xml' --data-binary @/tmp/permata-cred.xml "${JURL}/credentials/store/system/domain/_/createCredentials"
rm -f work/permata-secrets.env /tmp/permata-cred.xml /tmp/permata-jar.txt
curl -sk -u "${JENKINS_ADMIN_USER}:${JENKINS_ADMIN_PASS}" -H "Host: ${JHOST}" "${JURL}/credentials/store/system/domain/_/api/json?tree=credentials%5Bid%2CtypeName%5D" | jq -r '.credentials[] | "\(.id) \(.typeName)"'
# ekspektasi: create=200 dan daftar memuat permata-secrets-env Secret file
```

## 3.7 RBAC agent Jenkins

```bash
cat > work/yaml/jenkins-rbac.yaml <<'EOF'
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRole
metadata:
  name: jenkins-admin
rules:
- apiGroups: ["*"]
  resources: ["*"]
  verbs: ["*"]
EOF
kubectl apply -f work/yaml/jenkins-rbac.yaml --dry-run=server
kubectl apply -f work/yaml/jenkins-rbac.yaml
kubectl create clusterrolebinding jenkins-admin --clusterrole=jenkins-admin --serviceaccount=jenkins:jenkins --dry-run=client -o yaml | kubectl apply -f -
kubectl auth can-i get storageclasses --as=system:serviceaccount:jenkins:jenkins
kubectl auth can-i list kafkas --as=system:serviceaccount:jenkins:jenkins
# ekspektasi: can-i get storageclasses dan list kafkas = yes
```

## 3.8 Job Jenkins

### 3.8.1 Metode A: verifikasi job dari JCasC

```bash
curl -sk -u "admin:${JENKINS_ADMIN_PASS}" "https://jenkins.permata.playground.id/api/json?tree=jobs[name]" | python3 -m json.tool
# ekspektasi: enam job, yaitu infra-permata-deploy, infra-permata-teardown,
# confluent-permata-deploy, confluent-permata-teardown, confluent-permata-akses-testing,
# confluent-pre-deployment-checklist
```

```bash
for J in infra-permata-deploy infra-permata-teardown confluent-permata-deploy confluent-permata-teardown confluent-permata-akses-testing confluent-pre-deployment-checklist; do
  echo -n "${J}: "
  curl -sk -u "admin:${JENKINS_ADMIN_PASS}" "https://jenkins.permata.playground.id/job/${J}/config.xml" | grep -o 'CpsScmFlowDefinition' | head -n 1
done
# ekspektasi: enam baris CpsScmFlowDefinition
```

```bash
curl -sk -u "admin:${JENKINS_ADMIN_PASS}" "https://jenkins.permata.playground.id/job/confluent-permata-akses-testing/api/json?tree=property[parameterDefinitions[name,defaultValue]]" | python3 -m json.tool
# ekspektasi: parameter AKSES_CONFIRM default RUN dan PROJECT_DIR
```

```bash
# gate restart: bukti JCasC yang menulis job
kubectl -n jenkins delete pod jenkins-0
kubectl -n jenkins rollout status statefulset/jenkins --timeout=300s
curl -sk -u "admin:${JENKINS_ADMIN_PASS}" "https://jenkins.permata.playground.id/api/json?tree=jobs[name]" | grep -c '"name"'
# ekspektasi: pod Running, jumlah job tetap 6
```

### 3.8.2 Metode B: pembuatan manual (fallback)

| Job | Parameter | Default | Script Path |
|-----|-----------|---------|-------------|
| `infra-permata-deploy` | `INFRA_CONFIRM` | `PLAN` | `jenkins/Jenkinsfile-infra-permata-deploy` |
| `infra-permata-teardown` | `INFRA_TEARDOWN_CONFIRM` | `DRY-RUN` | `jenkins/Jenkinsfile-infra-permata-teardown` |
| `confluent-permata-deploy` | `DEPLOY_CONFIRM` | `PLAN` | `jenkins/Jenkinsfile-confluent-permata-deploy` |
| `confluent-permata-teardown` | `TEARDOWN_CONFIRM` | `DRY-RUN` | `jenkins/Jenkinsfile-confluent-permata-teardown` |
| `confluent-permata-akses-testing` | `AKSES_CONFIRM` | `RUN` | `jenkins/Jenkinsfile-confluent-permata-akses-testing` |
| `confluent-pre-deployment-checklist` | `CHECK_MODE` | `REPORT` | `jenkins/Jenkinsfile-confluent-pre-deployment-checklist` |

1. Klik **New Item**.
2. Isi nama job sesuai tabel.
3. Pilih **Pipeline**, klik **OK**.
4. Isi **Description** sesuai tabel job.
5. Centang **This project is parameterized**, tambah dua **String Parameter** sesuai tabel.
6. Pada **Pipeline**, pilih **Pipeline script from SCM**.
7. Pilih **SCM** = **Git**.
8. Isi **Repository URL** `file:///opt/confluent-permata/pipeline-repo/confluent-permata.git`.
9. Isi **Branch Specifier** `*/master`.
10. Biarkan **Credentials** kosong, karena Git local.
11. Isi **Script Path** sesuai tabel.
12. Klik **Save**.

Ekspektasi:

- Enam job muncul di daftar dengan dua parameter.
- Build dengan parameter default menjalankan PLAN atau DRY-RUN, bukan APPLY atau DELETE.

Referensi:
- https://github.com/jenkinsci/configuration-as-code-plugin/blob/master/integrations/src/test/resources/configuration-as-code/seeds/SeedJobTest_withSecurityConfig.yml
- https://www.jenkins.io/doc/pipeline/tour/hello-world/

---

# Section 4 Infra Job

Referensi:
- https://www.jenkins.io/doc/book/pipeline/

## 4.1 Jalankan infra deploy

```bash
# buka job infra-permata-deploy, Build with Parameters
# INFRA_CONFIRM=APPLY, klik Build, tunggu SUCCESS
kubectl get storageclass local-path -o jsonpath='{.reclaimPolicy} {.volumeBindingMode}{"\n"}'
kubectl -n traefik get svc traefik -o jsonpath='{.spec.externalIPs[0]} {.spec.ports[*].port}{"\n"}'
# ekspektasi: Retain WaitForFirstConsumer; 192.168.0.80 80 443
```

---

# Section 5 Confluent

Referensi:
- https://docs.confluent.io/operator/3.3/overview.html
- https://docs.confluent.io/operator/3.3/co-deploy-kafka.html
- https://docs.confluent.io/operator/3.3/co-kraft.html
- https://docs.confluent.io/operator/3.3/co-rbac.html
- https://docs.confluent.io/operator/3.3/co-storage.html
- https://docs.confluent.io/operator/3.3/co-authenticate-kafka.html
- https://docs.confluent.io/operator/3.3/co-mds.html
- https://docs.confluent.io/operator/3.3/co-configure-connect.html

## 5.1 Operator CFK

```bash
helm upgrade --install cfk-operator assets/charts/confluent-for-kubernetes-0.1718.99.tgz --namespace confluent-permata --set namespaced=true --set image.registry=lb-svr.playground.id:8082
kubectl -n confluent-permata rollout status deployment/confluent-operator --timeout=180s
# ekspektasi: operator ready
```

## 5.2 Kafka dan KRaft

```bash
bash scripts/generate-crs.sh
kubectl apply -f crs/kafka-kraft.yaml --dry-run=server
kubectl apply -f crs/confluent-components.yaml --dry-run=server
kubectl apply -f crs/rbac-rolebindings.yaml --dry-run=server
# ekspektasi: CR Kafka, komponen, dan rolebinding lolos dry-run server
```

```bash
# listener Kafka tetap SASL/PLAIN; varian all-LDAP belum diuji
# CFK 3.3.1 menolak jaasConfigPassThrough; MDS tetap memakai LDAP
cat > work/yaml/kafka-kraft.yaml <<'EOF'
apiVersion: platform.confluent.io/v1beta1
kind: KRaftController
metadata:
  name: kraftcontroller
  namespace: confluent-permata
spec:
  replicas: 3
  image:
    application: lb-svr.playground.id:8082/confluentinc/cp-server:8.3.2
    init: lb-svr.playground.id:8082/confluentinc/confluent-init-container:3.3.1
    pullSecretRef:
      - confluent-registry
  dataVolumeCapacity: 10Gi
  storageClass:
    name: local-path
  authorization:
    type: rbac
    superUsers:
      - User:svc-cflt-mds
      - User:svc-cflt-kafka
  podTemplate:
    securityContext:
      runAsNonRoot: true
      runAsUser: 1001
    podSecurityContext:
      fsGroup: 1001
    affinity:
      podAntiAffinity:
        requiredDuringSchedulingIgnoredDuringExecution:
          - labelSelector:
              matchExpressions:
                - key: platform.confluent.io/type
                  operator: In
                  values:
                    - kraftcontroller
            topologyKey: kubernetes.io/hostname
      nodeAffinity:
        requiredDuringSchedulingIgnoredDuringExecution:
          nodeSelectorTerms:
            - matchExpressions:
                - key: kubernetes.io/hostname
                  operator: In
                  values:
                    - cp-k8s-02.playground.id
                    - cp-k8s-03.playground.id
                    - cp-k8s-04.playground.id
  tls:
    secretRef: kraftcontroller-tls
  listeners:
    controller:
      tls:
        enabled: true
      authentication:
        type: plain
        jaasConfig:
          secretRef: credential-plain
  dependencies:
    mdsKafkaCluster:
      bootstrapEndpoint: kafka.confluent-permata.svc.cluster.local:9072
      authentication:
        type: plain
        jaasConfig:
          secretRef: credential-plain
      tls:
        enabled: true
        secretRef: kraftcontroller-tls
    metricsClient:
      url: https://controlcenter.confluent-permata.svc.cluster.local:9090
      authentication:
        type: mtls
      tls:
        enabled: true
        secretRef: prometheus-client-tls
---
apiVersion: platform.confluent.io/v1beta1
kind: Kafka
metadata:
  name: kafka
  namespace: confluent-permata
spec:
  replicas: 3
  image:
    application: lb-svr.playground.id:8082/confluentinc/cp-server:8.3.2
    init: lb-svr.playground.id:8082/confluentinc/confluent-init-container:3.3.1
    pullSecretRef:
      - confluent-registry
  dataVolumeCapacity: 20Gi
  storageClass:
    name: local-path
  podTemplate:
    securityContext:
      runAsNonRoot: true
      runAsUser: 1001
    podSecurityContext:
      fsGroup: 1001
    affinity:
      podAntiAffinity:
        requiredDuringSchedulingIgnoredDuringExecution:
          - labelSelector:
              matchExpressions:
                - key: platform.confluent.io/type
                  operator: In
                  values:
                    - kafka
            topologyKey: kubernetes.io/hostname
      nodeAffinity:
        requiredDuringSchedulingIgnoredDuringExecution:
          nodeSelectorTerms:
            - matchExpressions:
                - key: kubernetes.io/hostname
                  operator: In
                  values:
                    - cp-k8s-02.playground.id
                    - cp-k8s-03.playground.id
                    - cp-k8s-04.playground.id
  tls:
    secretRef: kafka-tls
  authorization:
    type: rbac
    superUsers:
      - User:svc-cflt-mds
      - User:svc-cflt-kafka
  metricReporter:
    enabled: false
  listeners:
    internal:
      authentication:
        type: plain
        jaasConfig:
          secretRef: credential-plain
      tls:
        enabled: true
    external:
      authentication:
        type: plain
        jaasConfig:
          secretRef: credential-plain
      tls:
        enabled: true
      externalAccess:
        type: staticForHostBasedRouting
        staticForHostBasedRouting:
          domain: permata.playground.id
          brokerPrefix: b
          port: 443
    replication:
      authentication:
        type: plain
        jaasConfig:
          secretRef: credential-plain
      tls:
        enabled: true
  services:
    mds:
      tls:
        enabled: true
      tokenKeyPair:
        secretRef: mds-token
      provider:
        type: ldap
        ldap:
          address: ldaps://wins-svr.playground.id:636
          authentication:
            type: simple
            simple:
              secretRef: credential
          configurations:
            userSearchBase: "OU=Confluent,DC=playground,DC=id"
            userSearchFilter: "(sAMAccountName={0})"
            userSearchScope: 2
            userNameAttribute: "sAMAccountName"
            userObjectClass: "user"
            groupSearchBase: "OU=Groups,OU=Confluent,DC=playground,DC=id"
            groupSearchFilter: "(member={0})"
            groupSearchScope: 2
            groupNameAttribute: "cn"
            groupMemberAttribute: member
            groupMemberAttributePattern: "CN=(.*),OU=.*"
            groupObjectClass: group
          tls:
            enabled: true
  configOverrides:
    server:
      # Workaround for CFK bug: KRaft mode configures controller listener with FileLoginModule
      - listener.name.controller.plain.sasl.jaas.config=${file:/mnt/secrets/credential-plain/plain-jaas.conf:sasl.jaas.config}
      # Include broker principal (svc-cflt-kafka) as init cluster admin so auth-reader can access _confluent-metadata-auth topic during startup
      - confluent.metadata.init.cluster.admins=User:svc-cflt-mds,User:svc-cflt-kafka
      - inter.broker.protocol.version=4.3
      - min.insync.replicas=2
      - unclean.leader.election.enable=false
      - confluent.metadata.server.user.store=LDAP
      - ldap.java.naming.provider.url=ldaps://wins-svr.playground.id
      - ldap.java.naming.security.authentication=simple
      - ldap.java.naming.security.protocol=SSL
      - ldap.java.naming.referrals=follow
      - ldap.user.search.base=OU=Confluent,DC=playground,DC=id
      - ldap.user.search.filter=(sAMAccountName={0})
      - ldap.user.search.scope=2
      - ldap.user.name.attribute=sAMAccountName
      - ldap.user.object.class=user
      - ldap.group.search.base=OU=Groups,OU=Confluent,DC=playground,DC=id
      - ldap.group.search.filter=(member={0})
      - ldap.group.name.attribute=cn
      - ldap.group.member.attribute=member
      - ldap.group.member.attribute.pattern=CN=(.*),OU=.*
      - ldap.group.object.class=group
      - ldap.search.mode=GROUPS
      # Telemetri broker ke Prometheus C3: mengisi tab Clients (producer,
      # consumer, share group). Tanpa ini tab Clients kosong.
      - confluent.telemetry.external.client.metrics.push.enabled=true
      - confluent.telemetry.external.client.metrics.delta.temporality=false
      - confluent.telemetry.external.client.metrics.subscription.interval.ms.list=60000
      - confluent.telemetry.external.client.metrics.subscription.metrics.list=org.apache.kafka.consumer.fetch.manager.fetch.latency.avg,org.apache.kafka.consumer.connection.creation.total,org.apache.kafka.consumer.fetch.manager.fetch.total,org.apache.kafka.consumer.fetch.manager.bytes.consumed.rate,org.apache.kafka.producer.bufferpool.wait.ratio,org.apache.kafka.producer.record.queue.time.avg,org.apache.kafka.producer.request.latency.avg,org.apache.kafka.producer.produce.throttle.time.avg,org.apache.kafka.producer.connection.creation.total,org.apache.kafka.producer.request.total,org.apache.kafka.producer.topic.byte.rate,org.apache.kafka.consumer.share.fetch.manager.fetch.latency.avg,org.apache.kafka.consumer.share.fetch.manager.fetch.total,org.apache.kafka.consumer.share.fetch.manager.bytes.consumed.rate
      - confluent.telemetry.exporter._c3.metrics.include=io.confluent.kafka.server.request.(?!.*delta).*|io.confluent.kafka.server.server.broker.state|io.confluent.kafka.server.replica.manager.leader.count|io.confluent.kafka.server.request.queue.size|io.confluent.kafka.server.broker.topic.failed.produce.requests.rate.1.min|io.confluent.kafka.server.tier.archiver.total.lag|io.confluent.kafka.server.request.total.time.ms.p99|io.confluent.kafka.server.broker.topic.failed.fetch.requests.rate.1.min|io.confluent.kafka.server.broker.topic.total.fetch.requests.rate.1.min|io.confluent.kafka.server.partition.caught.up.replicas.count|io.confluent.kafka.server.partition.observer.replicas.count|io.confluent.kafka.server.tier.tasks.num.partitions.in.error|io.confluent.kafka.server.broker.topic.bytes.out.rate.1.min|io.confluent.kafka.server.request.total.time.ms.p95|io.confluent.kafka.server.controller.active.controller.count|io.confluent.kafka.server.session.expire.listener.zookeeper.disconnects.total|io.confluent.kafka.server.request.total.time.ms.p999|io.confluent.kafka.server.controller.active.broker.count|io.confluent.kafka.server.request.handler.pool.request.handler.avg.idle.percent.rate.1.min|io.confluent.kafka.server.session.expire.listener.zookeeper.disconnects.rate.1.min|io.confluent.kafka.server.controller.unclean.leader.elections.rate.1.min|io.confluent.kafka.server.replica.manager.partition.count|io.confluent.kafka.server.controller.unclean.leader.elections.total|io.confluent.kafka.server.partition.replicas.count|io.confluent.kafka.server.broker.topic.total.produce.requests.rate.1.min|io.confluent.kafka.server.controller.offline.partitions.count|io.confluent.kafka.server.socket.server.network.processor.avg.idle.percent|io.confluent.kafka.server.partition.under.replicated|io.confluent.kafka.server.log.log.start.offset|io.confluent.kafka.server.log.tier.size|io.confluent.kafka.server.log.size|io.confluent.kafka.server.tier.fetcher.bytes.fetched.total|io.confluent.kafka.server.request.total.time.ms.p50|io.confluent.kafka.server.tenant.consumer.lag.offsets|io.confluent.kafka.server.session.expire.listener.zookeeper.expires.rate.1.min|io.confluent.kafka.server.log.log.end.offset|io.confluent.kafka.server.broker.topic.bytes.in.rate.1.min|io.confluent.kafka.server.partition.under.min.isr|io.confluent.kafka.server.partition.in.sync.replicas.count|io.confluent.telemetry.http.exporter.batches.dropped|io.confluent.telemetry.http.exporter.items.total|io.confluent.telemetry.http.exporter.items.succeeded|io.confluent.telemetry.http.exporter.send.time.total.millis|io.confluent.kafka.server.controller.leader.election.rate.(?!.*delta).*|io.confluent.telemetry.http.exporter.batches.failed|org.apache.kafka.consumer.(fetch.manager.fetch.latency.avg|connection.creation.total|fetch.manager.fetch.total|fetch.manager.bytes.consumed.rate)|org.apache.kafka.producer.(bufferpool.wait.ratio|record.queue.time.avg|request.latency.avg|produce.throttle.time.avg|connection.creation.total|request.total|topic.byte.rate)|org.apache.kafka.consumer.share.fetch.manager.(fetch.latency.avg|fetch.total|bytes.consumed.rate)
      - confluent.share.lag.calculator.enabled=true
      - share.coordinator.state.topic.replication.factor=1
      - share.coordinator.state.topic.min.isr=1
  dependencies:
    kafkaRest:
      authentication:
        type: bearer
        bearer:
          secretRef: mds-client-kafka
      tls:
        enabled: true
        secretRef: kafka-tls
    kRaftController:
      controllerListener:
        tls:
          enabled: true
        authentication:
          type: plain
          jaasConfig:
            secretRef: credential-plain
      clusterRef:
        name: kraftcontroller
    metricsClient:
      url: https://controlcenter.confluent-permata.svc.cluster.local:9090
      authentication:
        type: mtls
      tls:
        enabled: true
        secretRef: prometheus-client-tls
EOF
kubectl apply -f work/yaml/kafka-kraft.yaml --dry-run=server
kubectl apply -f work/yaml/kafka-kraft.yaml
# ekspektasi: KRaftController dan Kafka diterapkan
```

```bash
kubectl -n confluent-permata wait --for=condition=platform.confluent.io/cluster-ready kraftcontroller/kraftcontroller --timeout=900s
kubectl -n confluent-permata wait --for=condition=platform.confluent.io/cluster-ready kafka/kafka --timeout=900s
# ekspektasi: kedua condition met
```

```bash
kubectl -n confluent-permata get pods -l platform.confluent.io/type=kafka
kubectl -n confluent-permata get pvc
# ekspektasi: tiga pod Kafka Running, semua PVC Bound
```

## 5.3 KafkaRestClass

```bash
# rolebinding MDS lewat REST MDS di broker port 8090
# KafkaRestClass dengan endpoint eksplisit adalah jalur resmi
cat > work/yaml/kafka-restclass.yaml <<'EOF'
# kafka-restclass.yaml.template - KafkaRestClass 'default' untuk rolebinding MDS.
# Endpoint = REST MDS yang tertanam di broker (port 8090).
---
apiVersion: platform.confluent.io/v1beta1
kind: KafkaRestClass
metadata:
  name: default
  namespace: confluent-permata
spec:
  kafkaRest:
    endpoint: https://kafka.confluent-permata.svc.cluster.local:8090
    authentication:
      type: bearer
      bearer:
        secretRef: rest-credential
    tls:
      secretRef: kafka-tls
EOF
kubectl apply -f work/yaml/kafka-restclass.yaml --dry-run=server
kubectl apply -f work/yaml/kafka-restclass.yaml
# ekspektasi: KafkaRestClass diterapkan
```

```bash
kubectl -n confluent-permata get kafkarestclass default -o jsonpath='{.status.kafkaClusterID}{"\n"}'
# ekspektasi: clusterID terisi
```

## 5.4 RBAC

```bash
export KAFKA_CLUSTER_ID=$(kubectl -n confluent-permata get kafka kafka -o jsonpath='{.status.clusterID}')
echo "${KAFKA_CLUSTER_ID}"
# ekspektasi: cluster ID tercetak
```

```bash
cat > work/yaml/rbac.yaml <<'EOF'
# rbac-rolebindings.yaml.template :  MDS rolebinding untuk principal komponen Confluent.
# Tanpa ini, SR/Connect/ksqlDB/C3 crash dengan TopicAuthorizationException
# karena Kafka sudah authorization.type=rbac (root cause build #17).
# Principal = user LDAP yang dipakai secret bearer client-* (lihat create-secrets.sh).
#
# Catatan RBAC (2026-11-04): SystemAdmin saja TIDAK memberi akses operasi
# resource pada SR/Connect/ksqlDB. 403 "denied operation Write on Subject"
# terjadi saat binding hanya scope kafka-cluster. Komponen butuh binding ke
# cluster id masing-masing. Detail MDS CP 8.3:
#  - SecurityAdmin = role CLUSTER-LEVEL (tanpa resourcePatterns) pada cluster
#    id komponen → akses penuh subject/connector/stream/ksqlDB cluster.
#  - ResourceOwner pada kafka cluster WAJIB punya resourcePatterns (40002 kalau
#    kosong); pakai DeveloperWrite/DeveloperRead + PREFIXED pattern per topic.
#  - DeveloperManage juga wajib resourcePatterns, tidak bisa cluster-level.
# Placeholder KAFKA_CLUSTER_ID (gaya dollar-brace) bukan secret: baru diketahui
# setelah Kafka Ready, maka dibiarkan di file hasil generate dan di-substitusi
# saat apply (Jenkins query .status.clusterID dari cluster hidup).

# --- SystemAdmin dasar ---
# Akses awal tiap principal komponen. Role ini hanya cluster Kafka, bukan resource SR/Connect/ksqlDB.

apiVersion: platform.confluent.io/v1beta1
kind: ConfluentRolebinding
metadata:
  name: sr-system-admin
  namespace: confluent-permata
spec:
  principal:
    name: svc-cflt-sr
    type: user
  role: SystemAdmin

---

apiVersion: platform.confluent.io/v1beta1
kind: ConfluentRolebinding
metadata:
  name: connect-system-admin
  namespace: confluent-permata
spec:
  principal:
    name: svc-cflt-connect
    type: user
  role: SystemAdmin

---

apiVersion: platform.confluent.io/v1beta1
kind: ConfluentRolebinding
metadata:
  name: ksql-system-admin
  namespace: confluent-permata
spec:
  principal:
    name: svc-cflt-ksql
    type: user
  role: SystemAdmin

---

apiVersion: platform.confluent.io/v1beta1
kind: ConfluentRolebinding
metadata:
  name: c3-system-admin
  namespace: confluent-permata
spec:
  principal:
    name: svc-cflt-c3
    type: user
  role: SystemAdmin

---

# --- Schema Registry ---
# SecurityAdmin untuk cluster SR, DeveloperWrite/Read untuk subject ftest dengan pattern PREFIXED.

# SecurityAdmin cluster-level SR = akses penuh operasi subject (register/read).
apiVersion: platform.confluent.io/v1beta1
kind: ConfluentRolebinding
metadata:
  name: sr-securityadmin-cluster
  namespace: confluent-permata
spec:
  principal:
    name: svc-cflt-sr
    type: user
  clustersScopeByIds:
    schemaRegistryClusterId: id_schemaregistry_confluent-permata
    kafkaClusterId: ${KAFKA_CLUSTER_ID}
  role: SecurityAdmin

---

# Write/Read subject untuk API client (SecurityAdmin TIDAK cukup :  40301
# "denied operation Write on Subject"; DeveloperWrite+Subject pattern wajib).
apiVersion: platform.confluent.io/v1beta1
kind: ConfluentRolebinding
metadata:
  name: sr-ftest-devwrite-subject
  namespace: confluent-permata
spec:
  principal:
    name: svc-cflt-sr
    type: user
  clustersScopeByIds:
    schemaRegistryClusterId: id_schemaregistry_confluent-permata
    kafkaClusterId: ${KAFKA_CLUSTER_ID}
  role: DeveloperWrite
  resourcePatterns:
  - resourceType: Subject
    patternType: PREFIXED
    name: ftest

---

apiVersion: platform.confluent.io/v1beta1
kind: ConfluentRolebinding
metadata:
  name: sr-ftest-devread-subject
  namespace: confluent-permata
spec:
  principal:
    name: svc-cflt-sr
    type: user
  clustersScopeByIds:
    schemaRegistryClusterId: id_schemaregistry_confluent-permata
    kafkaClusterId: ${KAFKA_CLUSTER_ID}
  role: DeveloperRead
  resourcePatterns:
  - resourceType: Subject
    patternType: PREFIXED
    name: ftest

---

# --- Connect ---
# SecurityAdmin untuk cluster Connect, ResourceOwner dan Developer* untuk connector ftest.

# SecurityAdmin cluster-level Connect = lihat status; CRUD connector butuh
# ResourceOwner dengan resourcePattern Connector (SecurityAdmin saja → 403).
apiVersion: platform.confluent.io/v1beta1
kind: ConfluentRolebinding
metadata:
  name: connect-securityadmin-cluster
  namespace: confluent-permata
spec:
  principal:
    name: svc-cflt-connect
    type: user
  clustersScopeByIds:
    connectClusterId: confluent-permata.connect
    kafkaClusterId: ${KAFKA_CLUSTER_ID}
  role: SecurityAdmin

---

apiVersion: platform.confluent.io/v1beta1
kind: ConfluentRolebinding
metadata:
  name: connect-ftest-resourceowner
  namespace: confluent-permata
spec:
  principal:
    name: svc-cflt-connect
    type: user
  clustersScopeByIds:
    connectClusterId: confluent-permata.connect
    kafkaClusterId: ${KAFKA_CLUSTER_ID}
  role: ResourceOwner
  resourcePatterns:
  - resourceType: Connector
    patternType: PREFIXED
    name: ftest

---

# Akses topic worker Connect untuk topic fungsional (prefix ftest-*).
# MDS: DeveloperManage/Write/Read WAJIB resourcePatterns.
apiVersion: platform.confluent.io/v1beta1
kind: ConfluentRolebinding
metadata:
  name: connect-ftest-devmanage
  namespace: confluent-permata
spec:
  principal:
    name: svc-cflt-connect
    type: user
  clustersScopeByIds:
    kafkaClusterId: ${KAFKA_CLUSTER_ID}
  role: DeveloperManage
  resourcePatterns:
  - resourceType: Topic
    patternType: PREFIXED
    name: ftest

---

apiVersion: platform.confluent.io/v1beta1
kind: ConfluentRolebinding
metadata:
  name: connect-ftest-devwrite
  namespace: confluent-permata
spec:
  principal:
    name: svc-cflt-connect
    type: user
  clustersScopeByIds:
    kafkaClusterId: ${KAFKA_CLUSTER_ID}
  role: DeveloperWrite
  resourcePatterns:
  - resourceType: Topic
    patternType: PREFIXED
    name: ftest

---

apiVersion: platform.confluent.io/v1beta1
kind: ConfluentRolebinding
metadata:
  name: connect-ftest-devread
  namespace: confluent-permata
spec:
  principal:
    name: svc-cflt-connect
    type: user
  clustersScopeByIds:
    kafkaClusterId: ${KAFKA_CLUSTER_ID}
  role: DeveloperRead
  resourcePatterns:
  - resourceType: Topic
    patternType: PREFIXED
    name: ftest
  - resourceType: Group
    patternType: PREFIXED
    name: connect-ftest

---

# --- ksqlDB ---
# SecurityAdmin untuk eksekusi statement ksqlDB, Developer* untuk topic dan group ftest.

# SecurityAdmin cluster-level ksqlDB = eksekusi statement SQL.
apiVersion: platform.confluent.io/v1beta1
kind: ConfluentRolebinding
metadata:
  name: ksql-securityadmin-cluster
  namespace: confluent-permata
spec:
  principal:
    name: svc-cflt-ksql
    type: user
  clustersScopeByIds:
    ksqlClusterId: confluent-permata.ksqldb_
    kafkaClusterId: ${KAFKA_CLUSTER_ID}
  role: SecurityAdmin

---

# Akses topic untuk stream/table ksqlDB (auto-create + read/write, prefix ftest).
apiVersion: platform.confluent.io/v1beta1
kind: ConfluentRolebinding
metadata:
  name: ksql-ftest-devmanage
  namespace: confluent-permata
spec:
  principal:
    name: svc-cflt-ksql
    type: user
  clustersScopeByIds:
    kafkaClusterId: ${KAFKA_CLUSTER_ID}
  role: DeveloperManage
  resourcePatterns:
  - resourceType: Topic
    patternType: PREFIXED
    name: ftest

---

apiVersion: platform.confluent.io/v1beta1
kind: ConfluentRolebinding
metadata:
  name: ksql-ftest-devwrite
  namespace: confluent-permata
spec:
  principal:
    name: svc-cflt-ksql
    type: user
  clustersScopeByIds:
    kafkaClusterId: ${KAFKA_CLUSTER_ID}
  role: DeveloperWrite
  resourcePatterns:
  - resourceType: Topic
    patternType: PREFIXED
    name: ftest

---

apiVersion: platform.confluent.io/v1beta1
kind: ConfluentRolebinding
metadata:
  name: ksql-ftest-devread
  namespace: confluent-permata
spec:
  principal:
    name: svc-cflt-ksql
    type: user
  clustersScopeByIds:
    kafkaClusterId: ${KAFKA_CLUSTER_ID}
  role: DeveloperRead
  resourcePatterns:
  - resourceType: Topic
    patternType: PREFIXED
    name: ftest
  - resourceType: Group
    patternType: PREFIXED
    name: ftest

---

# --- Control Center ---
# ClusterAdmin lintas cluster dan scope eksplisit agar C3 menampilkan Connect, ksqlDB, dan SR.

# ClusterAccess untuk caller MDS (C3 melihat resource antar cluster).
apiVersion: platform.confluent.io/v1beta1
kind: ConfluentRolebinding
metadata:
  name: c3-cluster-access
  namespace: confluent-permata
spec:
  principal:
    name: svc-cflt-c3
    type: user
  clustersScopeByIds:
    kafkaClusterId: ${KAFKA_CLUSTER_ID}
  role: ClusterAdmin

---

# C3 butuh scope eksplisit per cluster untuk menampilkan Connect/ksqlDB/SR.
# Tanpa binding ini, visibility filter MDS membuang cluster dari UI walau
# koneksi sehat (GET /2.0/clusters/ksql balas []).
apiVersion: platform.confluent.io/v1beta1
kind: ConfluentRolebinding
metadata:
  name: c3-connect-clusteradmin
  namespace: confluent-permata
spec:
  principal:
    name: svc-cflt-c3
    type: user
  kafkaRestClassRef:
    name: default
  clustersScopeByIds:
    connectClusterId: confluent-permata.connect
    kafkaClusterId: ${KAFKA_CLUSTER_ID}
  role: ClusterAdmin

---

apiVersion: platform.confluent.io/v1beta1
kind: ConfluentRolebinding
metadata:
  name: c3-connect-connector
  namespace: confluent-permata
spec:
  principal:
    name: svc-cflt-c3
    type: user
  kafkaRestClassRef:
    name: default
  clustersScopeByIds:
    connectClusterId: confluent-permata.connect
  role: ResourceOwner
  resourcePatterns:
  - resourceType: Connector
    patternType: LITERAL
    name: "*"

---

apiVersion: platform.confluent.io/v1beta1
kind: ConfluentRolebinding
metadata:
  name: c3-ksql-resourceowner
  namespace: confluent-permata
spec:
  principal:
    name: svc-cflt-c3
    type: user
  kafkaRestClassRef:
    name: default
  clustersScopeByIds:
    ksqlClusterId: confluent-permata.ksqldb_
  role: ResourceOwner
  resourcePatterns:
  - resourceType: KsqlCluster
    patternType: LITERAL
    name: ksql-cluster

---

apiVersion: platform.confluent.io/v1beta1
kind: ConfluentRolebinding
metadata:
  name: c3-sr-resourceowner
  namespace: confluent-permata
spec:
  principal:
    name: svc-cflt-c3
    type: user
  kafkaRestClassRef:
    name: default
  clustersScopeByIds:
    schemaRegistryClusterId: id_schemaregistry_confluent-permata
  role: ResourceOwner
  resourcePatterns:
  - resourceType: Subject
    patternType: LITERAL
    name: "*"
  - resourceType: Kek
    patternType: LITERAL
    name: "*"
---

EOF
# ekspektasi: file work/yaml/rbac.yaml dibuat
```

```bash
envsubst < work/yaml/rbac.yaml | kubectl apply -f - --dry-run=server
envsubst < work/yaml/rbac.yaml | kubectl apply -f -
# ekspektasi: 21 ConfluentRoleBinding dibuat atau updated
```

```bash
kubectl -n confluent-permata get confluentrolebinding --no-headers -o custom-columns=NAME:.metadata.name,STATE:.status.state
# ekspektasi: semua STATE CREATED
```

```bash
kubectl -n confluent-permata wait --for=condition=platform.confluent.io/app-ready confluentrolebinding --all --timeout=300s
# ekspektasi: semua ConfluentRoleBinding app-ready
```

### 5.4.1 Platform administration

```bash
# SystemAdmin per cluster: Kafka, Schema Registry, Connect, ksqlDB
# daftar operator: PLATFORM_ADMINS di values/permata-config.env
cd /home/cflt_adm/projects/confluent-permata
. ./.env.permata
kubectl -n "${NAMESPACE}" get confluentrolebinding \
  -o custom-columns=NAME:.metadata.name,PRINCIPAL:.spec.principal.name,ROLE:.spec.role,STATE:.status.state \
  | grep -E "NAME|cflt_adm"
# ekspektasi: empat binding cflt-adm-* berstatus CREATED
```

```bash
cd /home/cflt_adm/projects/confluent-permata
# 1. tambah user ke PLATFORM_ADMINS, buat empat binding pola cflt-adm-*
# 2. terapkan lewat job APPLY, pastikan keempat binding CREATED sebelum login
kubectl -n confluent-permata get confluentrolebinding | grep -c CREATED
# ekspektasi: jumlah binding bertambah empat
```

## 5.5 Build plugin Connect (onDemand)

```bash
# Connect mengunduh plugin lewat init container; Nexus raw-hosted tanpa kredensial
# bawaan Nexus mematikan anonymous; buat role terbatas, lalu aktifkan anonim
curl -s -o /dev/null -w 'role=%{http_code}\n' -u "${NEXUS_USER}:${NEXUS_PASS}" \
  -X POST "${NEXUS_URL}/service/rest/v1/security/roles" \
  -H 'Content-Type: application/json' \
  -d '{"id":"permata-plugin-read","name":"permata-plugin-read","description":"Baca zip plugin di raw-hosted","privileges":["nx-repository-view-raw-raw-hosted-read","nx-repository-view-raw-raw-hosted-browse"],"roles":[]}'
# ekspektasi: role=200 dan role permata-plugin-read muncul di GET /service/rest/v1/security/roles
```

```bash
curl -s -o /dev/null -w 'user=%{http_code}\n' -u "${NEXUS_USER}:${NEXUS_PASS}" \
  -X PUT "${NEXUS_URL}/service/rest/v1/security/users/anonymous" \
  -H 'Content-Type: application/json' \
  -d '{"userId":"anonymous","firstName":"Anonymous","lastName":"User","emailAddress":"anonymous@example.org","source":"default","status":"active","roles":["permata-plugin-read"],"externalRoles":[]}'
# ekspektasi: user=204 dan user anonymous hanya punya role permata-plugin-read
```

```bash
curl -s -o /dev/null -w 'anon=%{http_code}\n' -u "${NEXUS_USER}:${NEXUS_PASS}" \
  -X PUT "${NEXUS_URL}/service/rest/v1/security/anonymous" \
  -H 'Content-Type: application/json' \
  -d '{"enabled":true,"userId":"anonymous","realmName":"NexusAuthorizingRealm"}'
curl -s -u "${NEXUS_USER}:${NEXUS_PASS}" "${NEXUS_URL}/service/rest/v1/security/anonymous" | jq -r '.enabled'
# ekspektasi: anon=200 dan nilai enabled true
```

```bash
curl -s -o /dev/null -w 'zip=%{http_code}\n' "${NEXUS_URL}/repository/raw-hosted/connectors/confluentinc-kafka-connect-syslog-1.5.19.zip"
curl -s -o /dev/null -w 'helm=%{http_code}\n' "${NEXUS_URL}/repository/helm-hosted/index.yaml"
# ekspektasi: zip=200 tanpa kredensial, helm=401 (repo lain tetap tertutup)
```

## 5.6 Komponen Confluent

```bash
# menutup kembali: PUT /service/rest/v1/security/anonymous enabled false
# plugin yang sudah terunduh tetap dipakai sampai pod berikutnya
cat > work/yaml/confluent-components.yaml <<'EOF'
apiVersion: platform.confluent.io/v1beta1
kind: Connect
metadata:
  name: connect
  namespace: confluent-permata
spec:
  authorization:
    type: rbac
  replicas: 2
  image:
    application: lb-svr.playground.id:8082/confluentinc/cp-server-connect:8.3.2
    init: lb-svr.playground.id:8082/confluentinc/confluent-init-container:3.3.1
    pullSecretRef:
      - confluent-registry
  # Plugin diunduh init container CFK dari Nexus raw-hosted (lihat 5.5).
  # checksum sha512 di bawah harus cocok dengan zip di assets/plugins.
  build:
    type: onDemand
    onDemand:
      storageLimit: 4G
      plugins:
        locationType: url
        url:
          - name: confluentinc-kafka-connect-datagen
            archivePath: http://lb-svr.playground.id:8081/repository/raw-hosted/connectors/confluentinc-kafka-connect-datagen-0.7.4.zip
            checksum: 60d00706a39e857c9259ad6460a5f5a4898e633622afc0be7f2647afa8dc473a57c9e34a33f11a01f98b2aaa3ef2f9df5b40347ed6797a7ab22df982cb8f621b
          - name: confluentinc-kafka-connect-http-source
            archivePath: http://lb-svr.playground.id:8081/repository/raw-hosted/connectors/confluentinc-kafka-connect-http-source-1.0.7.zip
            checksum: 8bbb1deb64f9eca5d4323cc5dd3f5d3562c02ba97e76293d98960a65cee78866f97e918b5ceecd355ca2eb415c23d8f94101cb633f5fe10c7451e1a1e029b31e
          - name: confluentinc-kafka-connect-jdbc
            archivePath: http://lb-svr.playground.id:8081/repository/raw-hosted/connectors/confluentinc-kafka-connect-jdbc-10.9.10.zip
            checksum: b6b7e226510612a573b42969900547781a97349c91c7ff7dd154c3e95004ae42d360bffda0ed7dfaf9d1527d76620ac4a06f9c62258a2667607f73a40e3fbae1
          - name: confluentinc-kafka-connect-s3
            archivePath: http://lb-svr.playground.id:8081/repository/raw-hosted/connectors/confluentinc-kafka-connect-s3-12.1.16.zip
            checksum: 27dd0947f7647812f9b7a42fe7e5456d5e1f13dd9f0b8d4b7e5b9a64e42aa2256b9c49ea6c2948526330f871bcb6125a203521034accd3d76dace84d93ef6ec1
          - name: confluentinc-kafka-connect-spooldir
            archivePath: http://lb-svr.playground.id:8081/repository/raw-hosted/connectors/confluentinc-kafka-connect-spooldir-2.0.72.zip
            checksum: 398c843dd73c26ba59583ef97b8d515c2930af7b312ae22f8d528724b575bcdf6bc34585bf9f3768947ed2b49bee8203ef8ef92e5a477f1ae37d8649bd3e7710
          - name: confluentinc-kafka-connect-syslog
            archivePath: http://lb-svr.playground.id:8081/repository/raw-hosted/connectors/confluentinc-kafka-connect-syslog-1.5.19.zip
            checksum: 193a8a1516344cd1644bb0a1da7e657420bd7baab622d2dd86c558371affce07c3b72220d00493c0f3b81e8f602435467b346282be3215a8ed580fc30bed360b
          - name: splunk-kafka-connect-splunk
            archivePath: http://lb-svr.playground.id:8081/repository/raw-hosted/connectors/splunk-kafka-connect-splunk-2.3.0.zip
            checksum: 6e5efe3a858bbc5a66f57d79317971a77aa602872de80f7c047495e6f5c6858d46dbe0f2b8760e432478c3ff076f81bd1c80808ff9f86c7ab0f1e133360377ed
  tls:
    secretRef: connect-tls
  podTemplate:
    probe:
      liveness:
        # Tujuh plugin di disk HDD membuat scan classpath lambat. Beri 20 menit
        # sebelum kubelet membunuh Connect.
        initialDelaySeconds: 300
        periodSeconds: 10
        failureThreshold: 120
        timeoutSeconds: 30
    securityContext:
      runAsNonRoot: true
      runAsUser: 1001
    podSecurityContext:
      fsGroup: 1001
    affinity:
      # Pool Connect hanya 1 node (CONNECT_NODE) dengan replicas=2:
      # required anti-affinity membuat connect-1 Pending permanen.
      # preferred tetap menyebar kalau ada node lain, tanpa memblokir schedulability.
      podAntiAffinity:
        preferredDuringSchedulingIgnoredDuringExecution:
          - weight: 100
            podAffinityTerm:
              labelSelector:
                matchLabels:
                  app: connect
              topologyKey: kubernetes.io/hostname
      nodeAffinity:
        requiredDuringSchedulingIgnoredDuringExecution:
          nodeSelectorTerms:
            - matchExpressions:
                - key: kubernetes.io/hostname
                  operator: In
                  values:
                    - cp-k8s-05.playground.id
  dependencies:
    kafka:
      bootstrapEndpoint: kafka.confluent-permata.svc.cluster.local:9071
      authentication:
        type: mtls
      tls:
        enabled: true
    mds:
      endpoint: https://kafka.confluent-permata.svc.cluster.local:8090
      tokenKeyPair:
        secretRef: mds-token
      authentication:
        type: bearer
        bearer:
          secretRef: client-connect
      tls:
        enabled: true
---
apiVersion: platform.confluent.io/v1beta1
kind: SchemaRegistry
metadata:
  name: schemaregistry
  namespace: confluent-permata
spec:
  authorization:
    type: rbac
  replicas: 2
  image:
    application: lb-svr.playground.id:8082/confluentinc/cp-schema-registry:8.3.2
    init: lb-svr.playground.id:8082/confluentinc/confluent-init-container:3.3.1
    pullSecretRef:
      - confluent-registry
  tls:
    secretRef: schemaregistry-tls
  podTemplate:
    securityContext:
      runAsNonRoot: true
      runAsUser: 1001
    podSecurityContext:
      fsGroup: 1001
    affinity:
      podAntiAffinity:
        requiredDuringSchedulingIgnoredDuringExecution:
          - labelSelector:
              matchLabels:
                app: schemaregistry
            topologyKey: kubernetes.io/hostname
      nodeAffinity:
        requiredDuringSchedulingIgnoredDuringExecution:
          nodeSelectorTerms:
            - matchExpressions:
                - key: kubernetes.io/hostname
                  operator: In
                  values:
                    - cp-k8s-05.playground.id
                    - cp-k8s-06.playground.id
  dependencies:
    kafka:
      bootstrapEndpoint: kafka.confluent-permata.svc.cluster.local:9071
      authentication:
        type: mtls
      tls:
        enabled: true
    mds:
      endpoint: https://kafka.confluent-permata.svc.cluster.local:8090
      tokenKeyPair:
        secretRef: mds-token
      authentication:
        type: bearer
        bearer:
          secretRef: client-sr
      tls:
        enabled: true
---
apiVersion: platform.confluent.io/v1beta1
kind: KsqlDB
metadata:
  name: ksqldb
  namespace: confluent-permata
spec:
  authorization:
    type: rbac
  replicas: 2
  image:
    application: lb-svr.playground.id:8082/confluentinc/cp-ksqldb-server:8.3.2
    init: lb-svr.playground.id:8082/confluentinc/confluent-init-container:3.3.1
    pullSecretRef:
      - confluent-registry
  dataVolumeCapacity: 10Gi
  storageClass:
    name: local-path
  tls:
    secretRef: ksqldb-tls
  podTemplate:
    securityContext:
      runAsNonRoot: true
      runAsUser: 1001
    podSecurityContext:
      fsGroup: 1001
    affinity:
      podAntiAffinity:
        requiredDuringSchedulingIgnoredDuringExecution:
          - labelSelector:
              matchLabels:
                app: ksqldb
            topologyKey: kubernetes.io/hostname
      nodeAffinity:
        requiredDuringSchedulingIgnoredDuringExecution:
          nodeSelectorTerms:
            - matchExpressions:
                - key: kubernetes.io/hostname
                  operator: In
                  values:
                    - cp-k8s-05.playground.id
                    - cp-k8s-06.playground.id
  dependencies:
    kafka:
      bootstrapEndpoint: kafka.confluent-permata.svc.cluster.local:9071
      authentication:
        type: mtls
      tls:
        enabled: true
    mds:
      endpoint: https://kafka.confluent-permata.svc.cluster.local:8090
      tokenKeyPair:
        secretRef: mds-token
      authentication:
        type: bearer
        bearer:
          secretRef: client-ksql
      tls:
        enabled: true
---
apiVersion: platform.confluent.io/v1beta1
kind: ControlCenter
metadata:
  name: controlcenter
  namespace: confluent-permata
spec:
  authorization:
    type: rbac
    kafkaRestClassRef:
      name: default
  replicas: 1
  image:
    application: lb-svr.playground.id:8082/confluentinc/cp-enterprise-control-center-next-gen:2.6.1
    init: lb-svr.playground.id:8082/confluentinc/confluent-init-container:3.3.1
    pullSecretRef:
      - confluent-registry
  dataVolumeCapacity: 10Gi
  storageClass:
    name: local-path
  tls:
    secretRef: controlcenter-tls
  services:
    prometheus:
      image: lb-svr.playground.id:8082/confluentinc/cp-enterprise-prometheus:2.6.1
      authentication:
        type: mtls
      tls:
        secretRef: prometheus-tls
      pvc:
        dataVolumeCapacity: 10Gi
        storageClass:
          name: local-path
    alertmanager:
      image: lb-svr.playground.id:8082/confluentinc/cp-enterprise-alertmanager:2.6.1
      authentication:
        type: mtls
      tls:
        secretRef: alertmanager-tls
  podTemplate:
    probe:
      liveness:
        periodSeconds: 10
        failureThreshold: 5
        timeoutSeconds: 500
    securityContext:
      runAsNonRoot: true
      # uid 1000 = appuser di semua image CP; selaras dengan fsGroup PVC.
      runAsUser: 1000
    podSecurityContext:
      fsGroup: 1000
    affinity:
      podAntiAffinity:
        requiredDuringSchedulingIgnoredDuringExecution:
          - labelSelector:
              matchLabels:
                app: controlcenter
            topologyKey: kubernetes.io/hostname
      nodeAffinity:
        requiredDuringSchedulingIgnoredDuringExecution:
          nodeSelectorTerms:
            - matchExpressions:
                - key: kubernetes.io/hostname
                  operator: In
                  values:
                    - cp-k8s-06.playground.id
  authentication:
    type: ldap
    ldap:
      secretRef: c3-ldap
      roles:
        - cflt-admins
      property:
        useLdaps: "true"
        contextFactory: "com.sun.jndi.ldap.LdapCtxFactory"
        hostname: "wins-svr.playground.id"
        port: "636"
        authenticationMethod: "simple"
        forceBindingLogin: "true"
        userBaseDn: "OU=Confluent,DC=playground,DC=id"
        userRdnAttribute: "sAMAccountName"
        userIdAttribute: "sAMAccountName"
        userObjectClass: "user"
        roleBaseDn: "OU=Groups,OU=Confluent,DC=playground,DC=id"
        roleNameAttribute: "cn"
        roleMemberAttribute: "member"
        roleObjectClass: "group"
        bindDn: ""
        bindPassword: ""
  dependencies:
    kafka:
      bootstrapEndpoint: kafka.confluent-permata.svc.cluster.local:9071
      authentication:
        type: mtls
      tls:
        enabled: true
    schemaRegistry:
      url: https://schemaregistry.confluent-permata.svc.cluster.local:8081
      tls:
        enabled: true
    connect:
      - name: connect
        url: https://connect.confluent-permata.svc.cluster.local:8083
        tls:
          enabled: true
    ksqldb:
      - name: ksqldb
        url: https://ksqldb.confluent-permata.svc.cluster.local:8088
        tls:
          enabled: true
    mds:
      endpoint: https://kafka.confluent-permata.svc.cluster.local:8090
      tokenKeyPair:
        secretRef: mds-token
      authentication:
        type: bearer
        bearer:
          secretRef: client-c3
      tls:
        enabled: true
    prometheusClient:
      url: https://controlcenter.confluent-permata.svc.cluster.local:9090
      authentication:
        type: mtls
      tls:
        enabled: true
        secretRef: prometheus-client-tls
    alertManagerClient:
      url: https://controlcenter.confluent-permata.svc.cluster.local:9093
      authentication:
        type: mtls
      tls:
        enabled: true
        secretRef: alertmanager-client-tls
EOF
kubectl apply -f work/yaml/confluent-components.yaml --dry-run=server
kubectl apply -f work/yaml/confluent-components.yaml
# ekspektasi: empat komponen Confluent diterapkan
```

```bash
kubectl -n confluent-permata wait --for=condition=platform.confluent.io/cluster-ready schemaregistry/schemaregistry --timeout=600s
kubectl -n confluent-permata wait --for=condition=platform.confluent.io/cluster-ready connect/connect --timeout=600s
kubectl -n confluent-permata wait --for=condition=platform.confluent.io/cluster-ready ksqldb/ksqldb --timeout=600s
kubectl -n confluent-permata wait --for=condition=platform.confluent.io/cluster-ready controlcenter/controlcenter --timeout=900s
# ekspektasi: keempat komponen cluster-ready
```

```bash
kubectl -n confluent-permata get pods
# ekspektasi: SR, Connect, ksqlDB, dan C3 Running
```

## 5.7 Routing

```bash
cat > work/yaml/bootstrap-service.yaml <<'EOF'
apiVersion: v1
kind: Service
metadata:
  name: kafka-bootstrap
  namespace: confluent-permata
  labels:
    confluent-platform: "true"
    platform.confluent.io/type: kafka
spec:
  type: ClusterIP
  selector:
    # Dua label ini terverifikasi ada di pod Kafka (docs CFK podAntiAffinity
    # memakai app: kafka; webhook CFK 3.3 memakai confluent-platform).
    app: kafka
    confluent-platform: "true"
  ports:
    - name: external
      port: 9092
      protocol: TCP
      targetPort: 9092
EOF
kubectl apply -f work/yaml/bootstrap-service.yaml --dry-run=server
kubectl apply -f work/yaml/bootstrap-service.yaml
# ekspektasi: Service kafka-bootstrap diterapkan
```

```bash
cat > work/yaml/traefik-routes.yaml <<'EOF'
apiVersion: traefik.io/v1alpha1
kind: IngressRouteTCP
metadata:
  name: kafka-bootstrap-tcp
  namespace: confluent-permata
spec:
  entryPoints:
    - websecure
  routes:
    - match: HostSNI(`kafka.permata.playground.id`) || HostSNI(`kafka-bootstrap.permata.playground.id`)
      services:
        - name: kafka-bootstrap
          namespace: confluent-permata
          port: 9092
  tls:
    passthrough: true
---
apiVersion: traefik.io/v1alpha1
kind: IngressRouteTCP
metadata:
  name: kafka-0-tcp
  namespace: confluent-permata
spec:
  entryPoints:
    - websecure
  routes:
    - match: HostSNI(`b0.permata.playground.id`)
      services:
        - name: kafka-0-internal
          port: 9092
  tls:
    passthrough: true
---
apiVersion: traefik.io/v1alpha1
kind: IngressRouteTCP
metadata:
  name: kafka-1-tcp
  namespace: confluent-permata
spec:
  entryPoints:
    - websecure
  routes:
    - match: HostSNI(`b1.permata.playground.id`)
      services:
        - name: kafka-1-internal
          port: 9092
  tls:
    passthrough: true
---
apiVersion: traefik.io/v1alpha1
kind: IngressRouteTCP
metadata:
  name: kafka-2-tcp
  namespace: confluent-permata
spec:
  entryPoints:
    - websecure
  routes:
    - match: HostSNI(`b2.permata.playground.id`)
      services:
        - name: kafka-2-internal
          port: 9092
  tls:
    passthrough: true
---
apiVersion: traefik.io/v1alpha1
kind: ServersTransport
metadata:
  name: controlcenter-transport
  namespace: confluent-permata
spec:
  serverName: controlcenter.permata.playground.id
  rootCAsSecrets:
    - rootca
---
apiVersion: traefik.io/v1alpha1
kind: IngressRoute
metadata:
  name: jenkins-http
  namespace: jenkins
spec:
  entryPoints:
    - websecure
  routes:
    - match: Host(`jenkins.permata.playground.id`)
      kind: Rule
      services:
        - name: jenkins
          namespace: jenkins
          port: 8080
  tls:
    secretName: traefik-tls
---
apiVersion: traefik.io/v1alpha1
kind: IngressRoute
metadata:
  name: controlcenter-http
  namespace: confluent-permata
spec:
  entryPoints:
    - websecure
  routes:
    - match: Host(`controlcenter.permata.playground.id`)
      kind: Rule
      services:
        - name: controlcenter
          namespace: confluent-permata
          port: 9021
          scheme: https
          serversTransport: controlcenter-transport
  tls:
    secretName: traefik-tls
EOF
kubectl apply -f work/yaml/traefik-routes.yaml --dry-run=server
kubectl apply -f work/yaml/traefik-routes.yaml
# ekspektasi: route Traefik diterapkan
```

```bash
cat > work/yaml/test-client.yaml <<'EOF'
apiVersion: v1
kind: Pod
metadata:
  name: test-client
  namespace: confluent-permata
  labels:
    app: test-client
spec:
  restartPolicy: Never
  imagePullSecrets:
    - name: confluent-registry
  securityContext:
    seccompProfile:
      type: RuntimeDefault
  containers:
    - name: curl
      image: lb-svr.playground.id:8082/curlimages/curl:8.10.0
      command: ["sleep", "infinity"]
      resources:
        requests:
          cpu: 10m
          memory: 16Mi
        limits:
          cpu: 100m
          memory: 64Mi
      securityContext:
        runAsNonRoot: true
        runAsUser: 100
        allowPrivilegeEscalation: false
        capabilities:
          drop: ["ALL"]
      # Sertifikat dipakai untuk verifikasi TLS server. Authentication
      # komponen memakai bearer token MDS, bukan client certificate.
      volumeMounts:
        - name: client-tls
          mountPath: /certs
          readOnly: true
  volumes:
    - name: client-tls
      secret:
        secretName: controlcenter-tls
EOF
kubectl apply -f work/yaml/test-client.yaml --dry-run=server
kubectl apply -f work/yaml/test-client.yaml
# ekspektasi: pod test-client diterapkan
```

```bash
kubectl -n confluent-permata wait --for=condition=Ready pod/test-client --timeout=180s
# ekspektasi: test-client Ready
```

---

# Section 6 Validasi

Referensi:
- https://docs.confluent.io/operator/3.3/co-monitoring.html
- https://docs.confluent.io/platform/8.3/kafka-rest/api.html

## 6.1 URL komponen

```bash
# hanya Control Center dan Jenkins punya route HTTP
# Schema Registry, Connect, ksqlDB memakai bearer token MDS lewat Service internal
curl -sk -o /dev/null -w 'controlcenter:%{http_code}\n' https://controlcenter.permata.playground.id/
curl -sk -o /dev/null -w 'jenkins:%{http_code}\n' https://jenkins.permata.playground.id/
# ekspektasi: 200, 302, 401, atau 403 sesuai autentikasi
```

```bash
for SVC in schemaregistry:8081 connect:8083 ksqldb:8088; do
  NAME="${SVC%%:*}"
  PORT="${SVC##*:}"
  CODE=$(kubectl -n confluent-permata exec test-client -- \
    curl -sk -o /dev/null -w '%{http_code}' \
    "https://${NAME}.confluent-permata.svc.cluster.local:${PORT}/" 2>/dev/null || true)
  echo "${NAME}:${CODE}"
done
# ekspektasi: ketiganya 401 atau 403 (bearer wajib)
```

## 6.2 C3 menampilkan cluster

```bash
TOKEN_C3=$(kubectl -n confluent-permata exec test-client -- env U=svc-cflt-c3 P="${C3_CLIENT_PASS}" sh -c 'curl -sk -u "$U:$P" https://kafka.confluent-permata.svc.cluster.local:8090/security/1.0/authenticate' | jq -r '.auth_token')
curl -sk -H "Authorization: Bearer ${TOKEN_C3}" https://controlcenter.permata.playground.id/2.0/clusters/connect
curl -sk -H "Authorization: Bearer ${TOKEN_C3}" https://controlcenter.permata.playground.id/2.0/clusters/ksql
curl -sk -H "Authorization: Bearer ${TOKEN_C3}" https://controlcenter.permata.playground.id/2.0/clusters/schema-registry
# ekspektasi: ketiga respons memuat clusterId
```

## 6.3 Telemetri

```bash
kubectl -n confluent-permata port-forward pod/controlcenter-0 19090:9090 >work/logs/pf-c3.log 2>&1 &
PF_PID=$!
sleep 5
curl -s --resolve controlcenter.confluent-permata.svc.cluster.local:19090:127.0.0.1 --cert certs/prometheus-client.crt --key certs/prometheus-client.key --cacert certs/rootca.crt "https://controlcenter.confluent-permata.svc.cluster.local:19090/api/v1/query?query=io_confluent_telemetry_http_exporter_items_succeeded" | jq -r '.data.result[0].value[1]'
kill "${PF_PID}"
# ekspektasi: angka lebih besar dari 0
```

## 6.4 Smoke test manual

```bash
# suite berjalan dari host, masuk ke pod test-client
# memakai bearer token MDS, mengecek SR, Connect, ksqlDB, C3, WebSocket
cd /home/cflt_adm/projects/confluent-permata
bash tests/run-functional-test.sh
# ekspektasi: FAIL=0 dan suite_rc=0
```

## 6.5 Peta port

| Komponen | Port | Protokol |
|---|---|---|
| Control Center | 9021 | HTTPS |
| Prometheus C3 | 9090 | HTTPS |
| Alertmanager C3 | 9093 | HTTPS |
| Schema Registry | 8081 | HTTPS + Bearer |
| Connect | 8083 | HTTPS + Bearer |
| ksqlDB | 8088 | HTTPS + Bearer |
| MDS | 8090 | HTTPS |
| Kafka internal | 9071 sampai 9074 | TCP |
| Kafka external | 9092 | TCP |
| KRaft controller | 9070 | TCP |

## 6.6 Job akses

### 6.6.1 `confluent-permata-akses-testing`

1. Klik job `confluent-permata-akses-testing`.
2. Klik **Build with Parameters**.
3. Isi `AKSES_CONFIRM` = `RUN`.
4. Pastikan `PROJECT_DIR` = `/opt/confluent-permata`.
5. Klik **Build**.
6. Klik nomor build di **Build History**.
7. Klik **Console Output**.
8. Cek baris `PASS=<jumlah> FAIL=0 (suite_rc=0)`.
9. Cek status build `Success`.

Ekspektasi:

- Baris `FAIL=0` dan `suite_rc=0`.
- Status build `Success`.

```bash
# buka Jenkins, login admin; Tab Clients C3 terisi setelah telemetri broker aktif
# pre-flight membuat ulang pod test-client bila tidak ada atau fase bukan Running
curl -sk -u "admin:${JENKINS_ADMIN_PASS}" "https://jenkins.permata.playground.id/job/confluent-permata-akses-testing/lastBuild/api/json?tree=result"
# ekspektasi: {"result":"SUCCESS"}
```

## 6.7 Job pre-deployment checklist

Referensi:
- https://docs.confluent.io/operator/3.3/co-plan-checklist.html
- https://docs.confluent.io/operator/3.3/co-supported-environments.html
- https://docs.confluent.io/operator/3.3/co-prepare.html
- https://docs.confluent.io/operator/3.3/co-plan-storage.html
- https://docs.confluent.io/operator/3.3/co-plan-network.html
- https://docs.confluent.io/operator/3.3/co-plan-security.html
- https://docs.confluent.io/operator/3.3/co-plan-sizing.html
- https://docs.confluent.io/operator/3.3/co-plan-availability.html

### 6.7.1 Jalankan dari Jenkins

1. Klik job `confluent-pre-deployment-checklist`.
2. Klik **Build with Parameters**.
3. Isi `CHECK_MODE` = `REPORT` untuk inventaris temuan, atau `STRICT` untuk memblokir deploy.
4. Pastikan `PROJECT_DIR` = `/opt/confluent-permata`.
5. Klik **Build**.
6. Klik **Console Output**, lalu cek baris `Ringkas: N pass, M fail, W warn, S skip`.
7. Buka artefak `precheck/pre-deployment-checklist.html` untuk laporan siap baca, atau `precheck/pre-deployment-checklist.md` untuk versi teks.

Ekspektasi:

- Artefak `precheck` dibuat dan dapat dibuka.
- Mode `REPORT` tidak menggagalkan build.

```bash
cd /home/cflt_adm/projects/confluent-permata
grep -E '^export CHECK_ACCEPTED=' values/permata-config.env
# ekspektasi: CHECK_ACCEPTED berisi S1-k8s S3-disk S6-total S6-broker-disk S4-dns
```

```bash
# temuan di luar daftar tetap memblok APPLY
cd /home/cflt_adm/projects/confluent-permata
bash scripts/pre-deployment-checklist.sh --strict --accept "S1-k8s S3-disk S6-total S6-broker-disk S4-dns" --out work/precheck
# ekspektasi: exit 0, baris "Diterima (tidak memblok STRICT)" berisi kelima ID
```

```bash
curl -sk -u "admin:${JENKINS_ADMIN_PASS}" "https://jenkins.permata.playground.id/job/confluent-pre-deployment-checklist/lastBuild/api/json?tree=result"
# ekspektasi: {"result":"SUCCESS"} pada mode REPORT
```

### 6.7.2 Jalankan manual

```bash
cd /home/cflt_adm/projects/confluent-permata
bash scripts/pre-deployment-checklist.sh --out work/precheck
# ekspektasi: tabel cek tercetak, baris terakhir "Ringkas: N pass, M fail, W warn, S skip", exit 0
```

```bash
cd /home/cflt_adm/projects/confluent-permata
bash scripts/pre-deployment-checklist.sh --strict --out work/precheck-strict
echo "exit=$?"
# ekspektasi: exit 1 selama masih ada temuan CRITICAL atau MAJOR berstatus FAIL
```

```bash
cd /home/cflt_adm/projects/confluent-permata
jq -r '.items[] | select(.status=="FAIL") | "\(.id) \(.severity) \(.detail)"' work/precheck/pre-deployment-checklist.json
# ekspektasi: satu baris per temuan yang harus ditutup sebelum apply
```

### 6.7.3 Item cek per doc

| Stage | Doc | Isi cek | Severity |
|---|---|---|---|
| S0 | tidak ada di doc | tool agent dan variabel `.env.permata` | CRITICAL |
| S1 | co-supported-environments, co-prepare | versi Kubernetes terhadap matriks CFK, Helm 3, chart CFK, arch, kernel, node | CRITICAL |
| S2 | co-prepare | namespace, 28 CRD, ServiceAccount dan RoleBinding operator, izin identitas deploy | CRITICAL |
| S3 | co-plan-storage | StorageClass, jenis blok, kapasitas, SC semua PVC, Connect dan Schema Registry stateless | CRITICAL dan WARN |
| S4 | co-plan-network | IP family, DNS, VIP, load balancer, TLS passthrough, port default | CRITICAL |
| S5 | co-plan-security | LDAP, masa berlaku sertifikat, TLS, SASL, RBAC, durabilitas, password plaintext | CRITICAL |
| S6 | co-plan-sizing | allocatable CPU dan memori, disk per broker, anti-affinity, replika | CRITICAL |
| S7 | co-plan-availability | RBAC tidak bisa dimatikan, mekanisme sertifikat TLS, TLS dan auth metrik, mekanisme akses eksternal, mekanisme secret, pengumpul log | MAJOR |
| S8 | co-plan-checklist Docker registry | registry dapat diakses dan semua image yang dipakai CR tersedia | CRITICAL |

### 6.7.4 Temuan yang harus ditutup sebelum apply

| ID | Temuan | Tindakan |
|---|---|---|
| S1-k8s | k8s 1.37 di luar dukungan CFK 3.3.1 (1.28 sampai 1.36) | pakai CFK 3.4.x atau tahan k8s di 1.36 |
| S3-disk | ephemeral-storage kurang dari 3614GiB | tambah node atau disk worker |
| S6-total | memori allocatable kurang dari 148GiB | tambah memori worker |
| S6-broker-disk | node broker kurang dari 1TiB | siapkan disk broker minimal 1TiB |
| S4-dns | `permata.playground.id` menuju IP publik | buat A record ke `${INGRESS_VIP}` di AD DNS |

```bash
# Kesiapan pipeline tidak dihitung sebagai kepatuhan
# isinya tool agent, runtime, durabilitas Kafka, aset, plugin, chart, helm 3
cd /home/cflt_adm/projects/confluent-permata
. ./.env.permata
getent hosts "${DOMAIN}"
# ekspektasi: satu baris berisi ${INGRESS_VIP}
```

```bash
# S1-k8s dan S6 hanya bisa ditutup dengan mengubah sizing atau versi cluster
cd /home/cflt_adm/projects/confluent-permata
assets/tools/helm3/helm show chart assets/charts/confluent-for-kubernetes-0.1718.99.tgz | awk '/^appVersion:/'
# ekspektasi: appVersion: 3.3.1, artinya rentang k8s 1.28 sampai 1.36
```

### 6.7.5 Pastikan artefak air-gap sudah di Nexus

```bash
cd /home/cflt_adm/projects/confluent-permata
. ./.env.permata
curl -sk -u "${NEXUS_USER}:${NEXUS_PASS}" "${NEXUS_URL}/service/rest/v1/search?repository=helm-hosted&name=confluent-for-kubernetes" | jq -r '.items[].version'
# ekspektasi: 0.1718.10 dan 0.1718.99
```

```bash
cd /home/cflt_adm/projects/confluent-permata
. ./.env.permata
curl -sk -o /dev/null -w 'plugins=%{http_code}\n' -u "${NEXUS_USER}:${NEXUS_PASS}" "${NEXUS_URL}/repository/raw-hosted/connectors/confluentinc-kafka-connect-http-source-1.0.7.zip"
# ekspektasi: plugins=200
```

```bash
cd /home/cflt_adm/projects/confluent-permata
set -a; . ./.env.permata; set +a
bash scripts/verify-registry-images.sh
# ekspektasi: semua image di assets/images.txt ada di registry, exit 0
```

## 6.8 Job monitoring Grafana

Referensi:
- https://docs.confluent.io/operator/3.3/co-monitor-cp.html#configure-prometheus-and-grafana
- https://github.com/confluentinc/jmx-monitoring-stacks/tree/main/jmxexporter-prometheus-grafana/cfk
- https://github.com/confluentinc/confluent-kubernetes-examples/tree/master/monitoring/grafana-dashboard

### 6.8.1 Jalankan

1. Klik job `confluent-permata-monitoring`.
2. Klik **Build with Parameters**.
3. Isi `MONITORING_CONFIRM` = `PLAN` untuk render chart dan validasi manifest.
4. Isi `MONITORING_CONFIRM` = `APPLY` untuk memasang namespace, secret, Prometheus, Grafana, dan route.
5. Klik **Build**.

Ekspektasi:

- `PLAN` menghasilkan manifest tanpa apply.
- `APPLY` memasang monitoring dan route.

```bash
# Prometheus bawaan C3 tidak bisa dipakai Grafana
# job monitoring memasang Prometheus dan Grafana terpisah di namespace monitoring
curl -sk -u "admin:${JENKINS_ADMIN_PASS}" "https://jenkins.permata.playground.id/job/confluent-permata-monitoring/lastBuild/api/json?tree=result"
# ekspektasi: {"result":"SUCCESS"}
```

### 6.8.2 Verifikasi

```bash
# buka Grafana di https://grafana.permata.playground.id, password dari Secret grafana-admin
kubectl -n monitoring get deploy,svc,pvc
kubectl get ingressroute -n monitoring
# ekspektasi: prometheus-server dan grafana Ready, PVC Bound, route grafana-http ada
```

```bash
kubectl -n monitoring port-forward svc/prometheus-server 9090:9090 >/dev/null 2>&1 &
sleep 3
curl -s "http://localhost:9090/api/v1/targets?state=active" | jq '[.data.activeTargets[] | select(.health=="up")] | length'
kill %1 2>/dev/null || true
# ekspektasi: minimal 26 target up (13 pod Confluent + 12 node/cAdvisor + Prometheus)
```

```bash
curl -s "http://grafana.monitoring.svc.cluster.local/api/health"
# ekspektasi: {"commit":"...","database":"ok","version":"..."} dari dalam cluster
```

### 6.8.3 Catatan operasi

---

# Section 7 Teardown

Referensi:
- https://github.com/rancher/local-path-provisioner#configuration
- https://kubernetes.io/docs/reference/setup-tools/kubeadm/kubeadm-reset/
- https://docs.confluent.io/operator/3.3/co-uninstall.html

## 7.1 Teardown Confluent

### 7.1.1 `confluent-permata-teardown` DRY-RUN

1. Klik job `confluent-permata-teardown`.
2. Klik **Build with Parameters**.
3. Isi `TEARDOWN_CONFIRM` = `DRY-RUN`.
4. Pastikan `PROJECT_DIR` = `/opt/confluent-permata`.
5. Klik **Build**.
6. Klik nomor build di **Build History**.
7. Klik **Console Output**.
8. Cek baris `MODE DRY-RUN: gate kebersihan dilewati.`

Ekspektasi:

- Baris `MODE DRY-RUN` tercetak.
- Tidak ada resource dihapus.

### 7.1.2 `confluent-permata-teardown` DELETE

1. Klik job `confluent-permata-teardown`.
2. Klik **Build with Parameters**.
3. Isi `TEARDOWN_CONFIRM` = `DELETE`.
4. Pastikan `PROJECT_DIR` = `/opt/confluent-permata`.
5. Klik **Build**.
6. Klik nomor build di **Build History**.
7. Klik **Console Output**.
8. Cek baris `VERIFIKASI BERSIH: namespace, PVC, dan PV tidak tersisa.`

Ekspektasi:

- Namespace, PVC, dan PV tidak tersisa.
- Status build `Success`.

```bash
# buka https://jenkins.permata.playground.id, login admin dengan password Section 0
kubectl get namespace confluent-permata
kubectl get pv -o custom-columns=NAME:.metadata.name,PHASE:.status.phase,NS:.spec.claimRef.namespace | grep confluent-permata
# ekspektasi: namespace dan PV tidak ada
```

## 7.2 Teardown infra

### 7.2.1 `infra-permata-teardown` DRY-RUN

1. Klik job `infra-permata-teardown`.
2. Klik **Build with Parameters**.
3. Isi `INFRA_TEARDOWN_CONFIRM` = `DRY-RUN`.
4. Pastikan `PROJECT_DIR` = `/opt/confluent-permata`.
5. Klik **Build**.
6. Klik nomor build di **Build History**.
7. Klik **Console Output**.
8. Cek baris `MODE DRY-RUN: tidak ada resource dihapus.`

Ekspektasi:

- Baris `MODE DRY-RUN` tercetak.
- Tidak ada resource dihapus.

### 7.2.2 `infra-permata-teardown` DELETE

1. Klik job `infra-permata-teardown`.
2. Klik **Build with Parameters**.
3. Isi `INFRA_TEARDOWN_CONFIRM` = `DELETE`.
4. Pastikan `PROJECT_DIR` = `/opt/confluent-permata`.
5. Klik **Build**.
6. Klik nomor build di **Build History**.
7. Klik **Console Output**.
8. Cek baris `VERIFIKASI TEARDOWN INFRA SELESAI.`

Ekspektasi:

- Namespace `traefik`, `cert-manager`, dan `local-path-storage` hilang.
- StorageClass `local-path` ikut terhapus.

```bash
# buka Jenkins, login admin; teardown juga melepas StorageClass local-path
# namespace local-path-storage ikut dilepas karena tidak ada data permanen
kubectl get namespace traefik cert-manager local-path-storage
kubectl get storageclass local-path
# ekspektasi: namespace dan StorageClass local-path tidak ada
```

### 7.2.3 Akses Jenkins setelah teardown infra

1. Buka terminal di `cp-k8s-01`. Teardown infra menghapus namespace `traefik`, jadi domain `https://jenkins.permata.playground.id` tidak dilayani. Pod Jenkins tetap berjalan.
2. Jalankan perintah port-forward di bawah.
3. Buka `http://192.168.0.80:8080` di browser.
4. Login `admin` dengan password dari Section 0.

```bash
kubectl -n jenkins port-forward --address 0.0.0.0 svc/jenkins 8080:8080
# ekspektasi: Forwarding from 0.0.0.0:8080 -> 8080
```

5. Buka terminal kedua, lalu jalankan gate HTTP di bawah.
6. Pastikan akses lewat domain pulih setelah `infra-permata-deploy` membuat ulang Traefik dan `traefik-tls`.

Ekspektasi:

- `http://192.168.0.80:8080/login` membalas 200.
- Domain Jenkins kembali dilayani setelah Traefik dan `traefik-tls` dibuat ulang.

```bash
curl -sS -o /dev/null -w '%{http_code}\n' http://192.168.0.80:8080/login
# ekspektasi: 200
```

## 7.3 Verifikasi bersih

```bash
kubectl get namespace
kubectl get pv
# ekspektasi: tidak ada namespace confluent-permata, traefik, cert-manager, local-path-storage; tidak ada PV local-path
```

## 7.4 Teardown local-path

```bash
# jalankan hanya bila StorageClass local-path akan dilepas
# scale down Jenkins dulu; data PVC di /data/local-path-provisioner per node
kubectl -n jenkins scale statefulset jenkins --replicas=0 2>/dev/null || true
kubectl -n jenkins get pods
# ekspektasi: tidak ada pod jenkins Running
```

```bash
# BEFORE: pastikan tidak ada PVC dan PV yang masih memakai local-path
kubectl get pvc -A --no-headers | grep local-path || echo "PVC-LOCAL-PATH-KOSONG"
kubectl get pv --no-headers | grep local-path || echo "PV-LOCAL-PATH-KOSONG"
# ekspektasi: PVC-LOCAL-PATH-KOSONG dan PV-LOCAL-PATH-KOSONG
```

```bash
# ACTION: hapus provisioner dan StorageClass
kubectl delete -f assets/manifests/local-path-storage.yaml --ignore-not-found
kubectl delete storageclass local-path --ignore-not-found
kubectl get storageclass local-path 2>/dev/null || echo "SC-LOCAL-PATH-HILANG"
# ekspektasi: SC-LOCAL-PATH-HILANG
```

```bash
# bersihkan direktori data di setiap node, bukan dari pod
# direktori berada di filesystem host
sudo rm -rf /data/local-path-provisioner
sudo ls -la /data | grep local-path-provisioner || echo "DATA-LOCAL-PATH-BERSIH"
# ekspektasi: DATA-LOCAL-PATH-BERSIH
```

```bash
kubectl get namespace local-path-storage 2>/dev/null || echo "NS-LOCAL-PATH-HILANG"
kubectl get pv --no-headers | grep local-path || echo "PV-LOCAL-PATH-KOSONG"
# ekspektasi: NS-LOCAL-PATH-HILANG dan PV-LOCAL-PATH-KOSONG
```

## 7.5 Teardown Kubernetes

```bash
# di control plane setelah namespace Confluent dan infra hilang
helm uninstall jenkins -n jenkins 2>/dev/null || true
kubectl delete namespace jenkins --wait=true --timeout=300s 2>/dev/null || true
kubectl get namespace
# ekspektasi: namespace jenkins hilang
```

```bash
# di setiap worker: cp-k8s-02 sampai cp-k8s-06
sudo kubeadm reset -f
sudo systemctl stop kubelet
sudo systemctl disable kubelet
sudo rm -rf /etc/kubernetes
sudo rm -rf /var/lib/kubelet
sudo rm -rf /var/lib/etcd
sudo rm -rf /etc/cni/net.d
sudo rm -rf /var/lib/cni
sudo rm -rf /var/lib/containerd
# ekspektasi: node bersih dari Kubernetes dan CNI
```

```bash
# di control plane cp-k8s-01
sudo kubeadm reset -f
sudo systemctl stop kubelet
sudo systemctl disable kubelet
sudo rm -rf /etc/kubernetes
sudo rm -rf /var/lib/kubelet
sudo rm -rf /var/lib/etcd
sudo rm -rf /etc/cni/net.d
sudo rm -rf /var/lib/cni
sudo rm -rf /var/lib/containerd
rm -rf /home/cflt_adm/.kube
sudo rm -rf /root/.kube
# ekspektasi: control plane bersih, kubeconfig hilang
```

```bash
command -v kubeadm
sudo test ! -d /etc/kubernetes
sudo test ! -d /var/lib/kubelet
sudo test ! -d /etc/cni/net.d
# ekspektasi: direktori Kubernetes tidak ada
```

## 7.6 Bersihkan host

```bash
cd /home/cflt_adm/projects/confluent-permata
rm -rf work
rm -rf certs
# ekspektasi: work dan certs hilang
```

```bash
cd /home/cflt_adm/projects/confluent-permata
cp .env.permata /home/cflt_adm/backups/confluent-permata/configs/.env.permata-$(date +%Y%m%d-%H%M%S)
rm -f .env.permata
# ekspektasi: .env.permata dihapus setelah backup
```

```bash
cd /home/cflt_adm/projects/confluent-permata
test ! -d work
test ! -d certs
test ! -f .env.permata
# ekspektasi: work, certs, dan .env.permata tidak ada
```

---

# Section 8 Handover

Referensi:
- https://kubernetes.io/docs/setup/production-environment/

## 8.1 Simpan bukti

```bash
kubectl -n confluent-permata get pods -o wide
kubectl -n confluent-permata get confluentrolebinding --no-headers -o custom-columns=NAME:.metadata.name,STATE:.status.state
kubectl get serversTransport -n confluent-permata
kubectl get storageclass local-path -o jsonpath='{.reclaimPolicy} {.volumeBindingMode}{"\n"}'
# ekspektasi: semua pod Running, semua rolebinding CREATED, satu ServersTransport, StorageClass local-path Retain WaitForFirstConsumer
```

## 8.2 Checklist

```bash
curl -sk -o /dev/null -w 'controlcenter:%{http_code}\n' https://controlcenter.permata.playground.id/
curl -sk -o /dev/null -w 'jenkins:%{http_code}\n' https://jenkins.permata.playground.id/
# ekspektasi: 200, 302, 401, atau 403
```
