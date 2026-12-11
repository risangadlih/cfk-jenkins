# Panduan Handover Confluent Permata

Dokumen ini untuk operator yang menjalankan cluster, teknis maupun non-teknis.
Perintah rinci ada di `runbook-confluent-v2.12.0.md`.

## Alur lima langkah

| Langkah | Job Jenkins | Parameter | Durasi | Hasil |
|---|---|---|---|---|
| 1 | `infra-permata-deploy` | `INFRA_CONFIRM=APPLY` | 10 sampai 15 menit | Calico, cert-manager, local-path, Traefik siap |
| 2 | `confluent-permata-deploy` | `DEPLOY_CONFIRM=APPLY` | 35 sampai 45 menit | Operator, Kafka, komponen, routing siap |
| 3 | `confluent-permata-akses-testing` | tanpa parameter | 5 sampai 10 menit | Semua gate akses lulus |
| 4 | `confluent-permata-teardown` | `TEARDOWN_CONFIRM=DELETE` | 10 sampai 20 menit | Namespace Confluent hilang |
| 5 | `infra-permata-teardown` | `INFRA_TEARDOWN_CONFIRM=DELETE` | 5 sampai 10 menit | Infra hilang, Calico tetap |

## Arti parameter

| Job | Parameter | Nilai | Arti |
|---|---|---|---|
| `infra-permata-deploy` | `INFRA_CONFIRM` | `PLAN` | Cek aset dan status, tidak apply |
| `infra-permata-deploy` | `INFRA_CONFIRM` | `APPLY` | Pasang pull-secret, Calico, cert-manager, local-path, Traefik |
| `confluent-permata-deploy` | `DEPLOY_CONFIRM` | `PLAN` | Validasi env, CR, dan aset, tidak apply |
| `confluent-permata-deploy` | `DEPLOY_CONFIRM` | `APPLY` | Deploy operator, Kafka/KRaft, komponen, routing, functional test |
| `confluent-permata-teardown` | `TEARDOWN_CONFIRM` | `DRY-RUN` | Snapshot saja, tidak hapus |
| `confluent-permata-teardown` | `TEARDOWN_CONFIRM` | `DELETE` | Hapus Confluent, namespace, PVC, dan PV |
| `infra-permata-teardown` | `INFRA_TEARDOWN_CONFIRM` | `DRY-RUN` | Snapshot saja, tidak hapus |
| `infra-permata-teardown` | `INFRA_TEARDOWN_CONFIRM` | `DELETE` | Hapus Traefik, cert-manager, dan local-path. Calico tetap |
| `infra-permata-teardown` | `INFRA_TEARDOWN_CONFIRM` | `DELETE-CNI` | Hapus Calico juga, hanya dari host |
| `confluent-permata-akses-testing` | `AKSES_CONFIRM` | `RUN` | Uji akses read-only, tidak mengubah cluster |
| Semua job | `PROJECT_DIR` | `/opt/confluent-permata` | Lokasi aset di PVC Jenkins. Jangan diubah kecuali PVC berbeda |

## URL akses

| Komponen | URL | Login |
|---|---|---|
| Control Center | https://controlcenter.permata.playground.id | `svc-cflt-c3` |
| Schema Registry | Service internal 8081 (mTLS) | sertifikat client |
| Connect | Service internal 8083 (mTLS) | sertifikat client |
| ksqlDB | Service internal 8088 (mTLS) | sertifikat client |
| Jenkins | https://jenkins.permata.playground.id | admin Jenkins |
| Traefik dashboard | https://traefik.permata.playground.id | basic auth Traefik |

## Cek cepat setelah deploy

1. Pastikan registry aktif Nexus `lb-svr.playground.id:8082`. Jalankan `scripts/verify-registry-images.sh`. Hasil harus `MISSING=0`.
2. Buka Control Center. Pastikan Connect, ksqlDB, dan Schema Registry muncul.
3. Buka tab Clients. Pastikan grafik producer dan consumer terisi.
4. Pastikan Schema Registry menampilkan daftar subject. Schema Registry wajib mTLS, jadi cek lewat C3 atau dari pod `test-client` dengan sertifikat client.
5. Jalankan job `confluent-permata-akses-testing`. Hasil harus SUCCESS.

## Arti status

| Status | Arti | Tindakan |
|---|---|---|
| SUCCESS | Semua gate lulus | Lanjut ke langkah berikutnya |
| FAILURE | Ada gate gagal | Buka console build, cari baris `GAGAL:` |
| UNSTABLE | Test lulus sebagian | Periksa ringkasan PASS/FAIL |
| BUILDING | Masih berjalan | Tunggu, jangan jalankan job lain |

## Batas aman teardown

1. `DELETE` tidak menghapus Calico. Aman dijalankan dari Jenkins.
2. `DELETE-CNI` menghapus Calico dan memutus jaringan pod. Jalankan hanya dari host.
3. Jangan jalankan teardown infra sebelum teardown Confluent selesai.
4. Jangan hapus PVC `jenkins` dan `confluent-project`.

## Eskalasi

1. Cek console build dan baris `GAGAL:`.
2. Cek `kubectl get pods -A` dan `kubectl get events`.
3. Cek image di registry dengan `scripts/verify-registry-images.sh`.
4. Cek Nexus bila memakai registry Nexus.
5. Bila masih gagal, simpan build number dan kirim log ke pemilik platform.
