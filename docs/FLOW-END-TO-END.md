# Flow End-to-End Confluent Permata

Satu siklus penuh dari infrastruktur sampai uji akses.

```
[0] Bootstrap Jenkins (host, sekali)
        |
        v
[1] infra-permata-deploy        APPLY
        |
        v
[2] confluent-permata-deploy    APPLY
        |
        v
[3] confluent-permata-akses-testing
        |
        v
[4] confluent-permata-teardown  DELETE
        |
        v
[5] infra-permata-teardown      DELETE
```

## Detail tiap langkah

| Langkah | Job dan parameter | Prasyarat | Gate | Rollback |
|---|---|---|---|---|
| 0 Bootstrap | `bootstrap-jenkins.sh` manual | Cluster, kubectl, helm, Traefik | `jenkins-0` Running | Hapus release Jenkins |
| 1 Infra | `infra-permata-deploy` `APPLY` | Aset dan image lengkap | StorageClass Retain, Traefik 80/443, Calico ready | `infra-permata-teardown` `DRY-RUN` lalu `DELETE` |
| 2 Confluent | `confluent-permata-deploy` `APPLY` | Infra lulus | Kafka RUNNING, komponen RUNNING, rolebinding CREATED | `confluent-permata-teardown` `DELETE` |
| 3 Akses | `confluent-permata-akses-testing` `RUN` | Deploy lulus | URL, C3, telemetry, mTLS negatif, functional `FAIL=0` | Tidak ada, read-only |
| 4 Teardown Confluent | `confluent-permata-teardown` `DELETE` | Bukti deploy tersimpan | Namespace hilang, PV bersih | Deploy ulang dari langkah 2 |
| 5 Teardown Infra | `infra-permata-teardown` `DELETE` | Teardown Confluent selesai | Namespace infra hilang, Calico tetap | Deploy ulang dari langkah 1 |

## Urutan manual dengan script

```bash
cd /home/cflt_adm/projects/confluent-permata
bash scripts/jenkins-build.sh infra-permata-deploy INFRA_CONFIRM APPLY
bash scripts/jenkins-build.sh confluent-permata-deploy DEPLOY_CONFIRM APPLY
bash scripts/jenkins-build.sh confluent-permata-akses-testing AKSES_CONFIRM RUN
bash scripts/jenkins-build.sh confluent-permata-teardown TEARDOWN_CONFIRM DELETE
bash scripts/jenkins-build.sh infra-permata-teardown INFRA_TEARDOWN_CONFIRM DELETE
# ekspektasi: tiap perintah berakhir build SUCCESS
```

## Titik henti

1. Jangan lanjut dari langkah 1 ke 2 bila gate infra gagal.
2. Jangan lanjut dari langkah 2 ke 3 bila functional test gagal.
3. Jangan teardown infrastruktur bila namespace Confluent masih ada.
4. Jangan pakai `DELETE-CNI` dari Jenkins.
