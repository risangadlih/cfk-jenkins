# Daftar script

| Script | Jalur | Dipakai oleh |
|---|---|---|
| `apply-ftest-rolebindings.sh` | `scripts/` | Job functional testing, rolebinding ftest |
| `apply-rolebindings.sh` | `scripts/` | Job `confluent-dev-rbac`, mode APPLY |
| `check-runbook-structure.py` | `scripts/` | Validasi struktur runbook |
| `create-csr.sh` | `scripts/` | Helper manual/lab, buat CSR PKI |
| `create-secrets.sh` | `scripts/` | Pipeline deploy dan runbook 0.1; principal dari `RBAC_PRINCIPAL` |
| `delete-functional-artifacts.sh` | `scripts/` | Job functional testing, mode DELETE |
| `delete-rolebindings-ftest.sh` | `scripts/` | Cleanup rolebinding ftest |
| `delete-rolebindings-managed.sh` | `scripts/` | Job `confluent-dev-rbac`, mode DELETE |
| `dev-lock.sh` | `scripts/` | Kunci lintas job pipeline |
| `generate-crds.sh` | `scripts/` | Pipeline deploy dan runbook, render CR |
| `pre-deployment-checklist.sh` | `scripts/` | Job `confluent-pre-deployment-checklist` |
| `render-dev-env.sh` | `scripts/` | Semua job Jenkins, rakit envfile |
| `seed-nexus-pvc.sh` | `scripts/` | Job bootstrap `confluent-dev-bootstrap`; mode DRY-RUN, APPLY, TEARDOWN |
| `verify-pki.sh` | `scripts/` | Job deploy mode APPLY, verifikasi Secret TLS |
| `verify-pvc-tools.sh` | `scripts/` | Semua job pipeline, cek tool dan Helm di PVC |
| `verify-registry-images.sh` | `scripts/` | Job deploy, cek image di Nexus |

Script di `scripts/` dipanggil pipeline atau runbook. Job bootstrap `confluent-dev-bootstrap` memakai
`seed-nexus-pvc.sh` dengan credential Jenkins `nexus-uploader` lewat netrc, tanpa
password di argumen perintah. Mode `DRY-RUN` hanya memverifikasi Nexus dan checksum,
`APPLY` menyalin 3 tool, helm, dan 2 chart ke PVC, `TEARDOWN` melepas file seed tanpa
akses Nexus.
