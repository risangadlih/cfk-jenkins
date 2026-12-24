# Image agent Jenkins Permata

Pod agent memakai image resmi `jenkins/inbound-agent:3398.v6017b_7079644-1-jdk21` dari Nexus. Tidak ada image agent kustom.

Semua tool pipeline dibaca dari PVC `confluent-project`:

- `assets/tools/bin`: `kubectl`, `jq`, `envsubst`, `unzip`
- `assets/tools/lib`: `libjq.so.1`, `libonig.so.5`
- `assets/tools/helm3`: `helm` v3.18.4

Setiap job memanggil `scripts/verify-pvc-tools.sh`. Checksum tool ada di `assets/tools.sha256` dan `assets/helm3.sha256`.

Image controller dengan plugin pinned dibangun dari `assets/images/jenkins-controller/Dockerfile`.
