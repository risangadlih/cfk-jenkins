# Dependency Aset Dev

File besar tidak disimpan di git. Tabel ini menentukan aset yang wajib ada di
PVC atau di-seed ke Nexus oleh job `dev-seed`, dan aset yang sengaja tidak dipakai.

| Aset | Dipakai oleh | Wajib |
|---|---|---|
| `assets/tools/helm3/helm` | Job Traefik, deploy, monitoring | ya |
| `assets/tools/bin/*`, `assets/tools.sha256` | Semua job pipeline lewat `scripts/verify-pvc-tools.sh` | ya |
| `assets/charts/traefik-41.7.1.tgz` | Job Traefik | ya |
| `assets/charts/confluent-for-kubernetes-0.1718.99.tgz` | Job deploy Confluent | ya |
| `assets/charts/prometheus-31.0.2.tgz` | `scripts/deploy-monitoring.sh` | ya |
| `assets/charts/grafana-10.5.15.tgz` | `scripts/deploy-monitoring.sh` | ya |
| `assets/dashboards` | `scripts/deploy-monitoring.sh` | ya |
| `assets/images.txt` | `scripts/pre-deployment-checklist.sh` | ya |
| `assets/tools.sha256` | `scripts/verify-pvc-tools.sh`, job `dev-seed` | ya |
| `assets/helm3.sha256` | Preflight Traefik, job `dev-seed`; checksum binary Helm v3.18.4 | ya |
| `assets/charts.sha256` | Preflight Traefik, job `dev-seed`; checksum 4 chart | ya |
| `assets/plugins/SHA256SUMS-connectors.txt` | `scripts/pre-deployment-checklist.sh`, job `dev-seed` | ya |
| `assets/plugins/*.zip` | Job `confluent-dev-deploy` mengunduh dari Nexus | tidak di git |
| `assets/charts/jenkins-5.9.66.tgz` | Tidak dipakai, Jenkins sudah terpasang | tidak |
| `assets/charts/cert-manager-v1.21.2.tgz` | Tidak dipakai, hanya job infra lab | tidak |
| `assets/tools/helm-v4.3.0-linux-amd64.tar.gz` | Tidak dipakai, CFK membutuhkan Helm 3 | tidak |
| `assets/manifests/calico-v3.33.0.yaml` | Tidak dipakai, hanya job infra lab | tidak |
| `assets/manifests/local-path-storage.yaml` | Tidak dipakai, NKP memakai CSI sendiri | tidak |

Referensi:
- https://github.com/helm/helm/releases/tag/v3.18.4
- https://docs.confluent.io/operator/3.3/co-supported-environments.html
- https://docs.confluent.io/operator/3.3/co-custom-registry.html

Catatan agent: image dev adalah image resmi `jenkins/inbound-agent:3398.v6017b_7079644-1-jdk21` yang dimirror ke Nexus. Tool statis, chart, dan plugin di-seed ke PVC oleh job `dev-seed`.

Template Kubernetes cloud Jenkins dengan label `cflt-agent` wajib memakai image itu. Nilai image ada di konfigurasi Jenkins, bukan di repo. Periksa lewat Manage Jenkins > Clouds > Kubernetes > Pod Templates.

Catatan TLS: mode `external-pki` memakai tiga file dari PKI per komponen, yaitu `fullchain.pem`, `cacerts.pem`, dan `privkey.pem`. Ketiganya disimpan sebagai Jenkins Secret file credential `dev-pki-fullchain`, `dev-pki-privkey`, dan `dev-pki-cacerts`, bukan di repo. Root CA private key tidak dipakai. CSR dibuat oleh `scripts/create-csr.sh`, verifikasi oleh `scripts/verify-pki.sh`. Prometheus dan Alertmanager tidak memakai mTLS sesuai batasan CFK 3.3.

Catatan Helm: CFK 3.3 membutuhkan Helm 3. Versi yang dipakai v3.18.4 dengan checksum `84d06a0f5ba17fd9c4d9912613453cdaa95a4f59c8baf20c195b74310b009ea6`.
Biner dev memakai `assets/tools/helm3/helm` dan tidak disimpan di git.
