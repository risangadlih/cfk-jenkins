# Dependency Aset Dev

File besar tidak disimpan di git. Tabel ini menentukan aset yang wajib ada di
PVC atau di-seed ke Nexus oleh job `confluent-dev-bootstrap`, dan aset yang sengaja tidak dipakai.

| Aset | Dipakai oleh | Wajib |
|---|---|---|
| `assets/tools/helm3/helm` | Job Traefik, deploy | ya |
| `assets/tools/bin/*`, `assets/tools.sha256` | Semua job pipeline lewat `scripts/verify-pvc-tools.sh` | ya |
| `assets/charts/traefik-41.7.1.tgz` | Job Traefik | ya |
| `assets/charts/confluent-for-kubernetes-0.1718.99.tgz` | Job deploy Confluent | ya |
| `assets/images.txt` | `scripts/pre-deployment-checklist.sh` | ya |
| `assets/tools.sha256` | `scripts/verify-pvc-tools.sh`, job `confluent-dev-bootstrap` | ya |
| `assets/helm3.sha256` | Preflight Traefik, job `confluent-dev-bootstrap`; checksum binary Helm v3.19.5 | ya |
| `assets/charts.sha256` | Preflight Traefik, job `confluent-dev-bootstrap`; checksum 2 chart | ya |
| `assets/plugins/SHA256SUMS-connectors.txt` | `scripts/pre-deployment-checklist.sh`; connector opsional | tidak |
| `assets/plugins/*.zip` | Opsional; tidak wajib untuk bootstrap atau deploy | tidak di git |
| `assets/charts/jenkins-5.9.66.tgz` | Tidak dipakai, Jenkins sudah terpasang | tidak |
| `assets/charts/cert-manager-v1.21.2.tgz` | Tidak dipakai, hanya job infra lab | tidak |
| `assets/tools/helm-v4.3.0-linux-amd64.tar.gz` | Tidak dipakai, CFK membutuhkan Helm 3 | tidak |
| `assets/manifests/calico-v3.33.0.yaml` | Tidak dipakai, hanya job infra lab | tidak |
| `assets/manifests/local-path-storage.yaml` | Tidak dipakai, NKP memakai CSI sendiri | tidak |

Referensi:
- https://github.com/helm/helm/releases/tag/v3.19.5
- https://docs.confluent.io/operator/3.3/co-supported-environments.html
- https://docs.confluent.io/operator/3.3/co-custom-registry.html

Catatan agent: image dev adalah image resmi `jenkins/inbound-agent:3398.v6017b_7079644-1-jdk21` yang dimirror ke Nexus. Tool statis (kubectl v1.31.4, jq 1.7.1, envsubst GNU gettext 0.23.1), Helm v3.19.5, dan chart di-seed ke PVC oleh job `confluent-dev-bootstrap`. Plugin connector opsional dan tidak menjadi blocker. CFK 3.3 mendukung Kubernetes 1.28 sampai 1.36 dan Helm 3; gate versi tool lain hanya uji fungsional.

Template Kubernetes cloud Jenkins dengan label `cflt-agent` wajib memakai image itu. Nilai image ada di konfigurasi Jenkins, bukan di repo. Periksa lewat Manage Jenkins > Clouds > Kubernetes > Pod Templates.

Catatan TLS: mode `external-pki` memakai tiga file dari PKI per komponen, yaitu `fullchain.pem`, `cacerts.pem`, dan `privkey.pem`. Ketiganya disimpan sebagai Jenkins Secret file credential `dev-pki-fullchain`, `dev-pki-privkey`, dan `dev-pki-cacerts`, bukan di repo. Root CA private key tidak dipakai. CSR dibuat oleh tim PKI atau operator; `scripts/create-csr.sh` tersedia sebagai helper manual/lab. Verifikasi Secret dan rantai sertifikat dijalankan job deploy lewat `scripts/verify-pki.sh`.

Catatan Helm: CFK 3.3 membutuhkan Helm 3. Versi yang dipakai v3.19.5 dengan checksum `73f2015c8527caa649e902c0c8c2acca702b21aaad9161b23ea4dc1d24ce3a66`.
Biner dev memakai `assets/tools/helm3/helm` dan tidak disimpan di git.
