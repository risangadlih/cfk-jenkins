# Daftar CR dan template

File `.yaml.template` adalah sumber. File `.yaml` adalah hasil render `scripts/generate-crs.sh` dan tidak tracked (gitignored).

| Template | Hasil | Isi | Urutan apply |
|---|---|---|---|
| `kafka-kraft.yaml.template` | `kafka-kraft.yaml` | KRaftController dan Kafka, 2 dokumen | 1 |
| `kafka-restclass.yaml.template` | `kafka-restclass.yaml` | KafkaRestClass default | 2 |
| `rbac-rolebindings.yaml.template` | `rbac-rolebindings.yaml` | 21 ConfluentRoleBinding (komponen, C3, cleanup suite) | 3 |
| `rbac-ftest-rolebindings.yaml.template` | `rbac-ftest-rolebindings.yaml` | 10 ConfluentRoleBinding uji fungsional (`-ftest-`) | 4 |
| `confluent-components.yaml.template` | `confluent-components.yaml` | Connect, Schema Registry, ksqlDB, Control Center | 5 |
| `bootstrap-service.yaml.template` | `bootstrap-service.yaml` | Service kafka-bootstrap | 6 |
| `traefik-routes.yaml.template` | `traefik-routes.yaml` | ServersTransport, IngressRoute, IngressRouteTCP | 6 |
| `test-client.yaml` | tidak ada | Pod curl untuk functional test | 7 |

Kafka/KRaft dan komponen dipisah karena gate Ready harus lulus sebelum tahap berikutnya. KafkaRestClass menunjuk REST MDS di broker (port 8090).

Rolebinding dasar diterapkan job `confluent-dev-rbac`. Sepuluh binding `-ftest-` diterapkan dan dihapus job `confluent-dev-functional-testing` mode `RUN`/`DELETE`. Semua principal di kedua template memakai `${RBAC_PRINCIPAL}`; dev mengisi `cflt_adm`.

Schema Registry, Connect, dan ksqlDB memakai mTLS inbound (`authentication.type: mtls`, `sslClientAuthentication: required`). Akses hanya lewat Service internal dengan sertifikat client, tanpa route Traefik. Control Center tetap punya route HTTP.

Connect tidak memakai PVC plugin. `spec.build.type: onDemand` mengunduh tujuh zip dari Nexus `raw-hosted/connectors` lewat init container CFK, dengan `checksum` sha512 yang ditulis langsung di template. Nexus wajib melayani unduhan plugin tanpa kredensial.
