# Image agent Jenkins

Pipeline dev memakai image resmi `jenkins/inbound-agent:3398.v6017b_7079644-1-jdk21`
yang dimirror ke Nexus `lb-svr.playground.id:8082` sebelum pod template `cflt-agent`
dipakai. Image tidak dibangun ulang.

Tool statis, Helm v3.19.5, dan chart disiapkan job bootstrap
`confluent-dev-bootstrap` ke PVC `confluent-project`:

- `assets/tools/bin`: kubectl, jq (static 1.7.1), envsubst (GNU gettext 0.23.1)
- `assets/tools/helm3/helm`: Helm v3.19.5
- `assets/charts`: traefik, confluent-for-kubernetes
- `assets/plugins`: opsional, tidak menjadi blocker bootstrap

Job bootstrap mendukung mode `DRY-RUN`, `APPLY`, dan `TEARDOWN`.

Verifikasi tool lewat job pipeline atau:

```bash
PROJECT_DIR=/opt/confluent-permata REPO_DIR=$PWD bash scripts/verify-pvc-tools.sh
# ekspektasi: TOOLS-OK
```

Image agent dibuktikan oleh stage `Tools` job Traefik dengan baris `image: "lb-svr.playground.id:8082/jenkins/inbound-agent:3398.v6017b_7079644-1-jdk21"`.
