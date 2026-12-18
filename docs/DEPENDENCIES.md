# Dependency Aset Dev

File besar tidak disimpan di git. Tabel ini menentukan aset yang wajib ada di
worktree dev, dan aset yang sengaja tidak dipakai.

| Aset | Dipakai oleh | Wajib |
|---|---|---|
| `assets/tools/helm3/helm` | Runbook dev Section 3, 5, 9 | ya |
| `assets/charts/traefik-41.7.1.tgz` | Runbook dev Section 3.1 | ya |
| `assets/charts/confluent-for-kubernetes-0.1718.99.tgz` | Runbook dev Section 5.1 | ya |
| `assets/charts/prometheus-31.0.2.tgz` | `scripts/deploy-monitoring.sh` | ya |
| `assets/charts/grafana-10.5.15.tgz` | `scripts/deploy-monitoring.sh` | ya |
| `assets/dashboards` | `scripts/deploy-monitoring.sh` | ya |
| `assets/images.txt` | `scripts/pre-deployment-checklist.sh` | ya |
| `assets/tools.sha256` | Stage `Tools` job Traefik; manifest checksum tool dari Nexus | ya |
| `assets/helm3.sha256` | Preflight Traefik; checksum binary Helm v3.22.1 | ya |
| `assets/charts.sha256` | Preflight Traefik; checksum chart `traefik-41.7.1.tgz` | ya |
| `assets/plugins/SHA256SUMS-connectors.txt` | `scripts/pre-deployment-checklist.sh` | ya |
| `assets/images/jenkins-agent/Dockerfile` | Build agent dev `jenkins/inbound-agent:cflt-tools` di Nexus | ya |
| `assets/charts/jenkins-5.9.66.tgz` | Tidak dipakai, Jenkins sudah terpasang | tidak |
| `assets/charts/cert-manager-v1.21.2.tgz` | Tidak dipakai, hanya job infra lab | tidak |
| `assets/tools/helm-v4.3.0-linux-amd64.tar.gz` | Tidak dipakai, CFK membutuhkan Helm 3 | tidak |
| `assets/plugins/*.zip` | Tidak dipakai, plugin sudah ada di Nexus | tidak |
| `assets/manifests/calico-v3.33.0.yaml` | Tidak dipakai, hanya job infra lab | tidak |
| `assets/manifests/local-path-storage.yaml` | Tidak dipakai, NKP memakai CSI sendiri | tidak |

Referensi:
- https://github.com/helm/helm/releases/tag/v3.22.1
- https://docs.confluent.io/operator/3.3/co-supported-environments.html
- https://docs.confluent.io/operator/3.3/co-custom-registry.html

Catatan agent: image dev adalah `jenkins/inbound-agent:cflt-tools`. Belum ada di Nexus permata, jadi wajib masuk `assets/images.txt` untuk mirror.

Template Kubernetes cloud Jenkins dengan label `cflt-agent` juga wajib memakai image itu. Nilai image ada di konfigurasi Jenkins, bukan di repo. Periksa lewat Manage Jenkins > Clouds > Kubernetes > Pod Templates.

Catatan TLS: mode `external-pki` memakai tiga file dari PKI per komponen, yaitu `fullchain.pem`, `cacerts.pem`, dan `privkey.pem`. Ketiganya disimpan sebagai Jenkins Secret file credential `dev-pki-fullchain`, `dev-pki-privkey`, dan `dev-pki-cacerts`, bukan di repo. Root CA private key tidak dipakai. CSR dibuat oleh `scripts/create-csr.sh`, verifikasi oleh `scripts/verify-pki.sh`. Prometheus dan Alertmanager tidak memakai mTLS sesuai batasan CFK 3.3.

Catatan Helm: CFK 3.3 membutuhkan Helm 3. Versi yang direkomendasikan 3.22.1.
Biner dev memakai `assets/tools/helm3/helm` dan tidak disimpan di git.
