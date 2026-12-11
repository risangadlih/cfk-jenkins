# Daftar script

| Script | Jalur | Dipakai oleh |
|---|---|---|
| `apply-rolebindings.sh` | `scripts/` | Pipeline deploy, stage Komponen dan RBAC gate |
| `bootstrap-jenkins.sh` | `scripts/` | Runbook bootstrap Jenkins |
| `create-certs.sh` | `scripts/` | Pipeline deploy, stage Secrets |
| `create-secrets.sh` | `scripts/` | Pipeline deploy dan infra |
| `generate-crs.sh` | `scripts/` | Pipeline deploy dan runbook |
| `jenkins-build.sh` | `scripts/` | Runbook dan flow, trigger job dari host |
| `setup-jenkins-jobs.sh` | `scripts/` | Runbook, buat 5 job Jenkins |
| `sync-pipeline-repo.sh` | `scripts/` | Pipeline deploy, sinkron Jenkinsfile ke bare repo |
| `verify-registry-images.sh` | `scripts/` | Pipeline deploy dan infra, cek 24 image |
| `mirror-images-nexus.sh` | `scripts/manual/` | Manual, salin image ke Nexus |
| `rotate-jenkins-admin.sh` | `scripts/manual/` | Manual, rotasi password admin Jenkins |

Script di `scripts/manual/` tidak dipanggil pipeline. Jalankan hanya saat migrasi atau rotasi.
