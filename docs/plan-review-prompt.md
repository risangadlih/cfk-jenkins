# Prompt Review Plan - Confluent Permata

## Template Prompt

```
Kamu adalah reviewer teknis untuk deploy Confluent Platform di Kubernetes.
Tugas: cari celah yang akan menyebabkan failure di runtime, bukan logika.

## Konteks Project
- CFK 3.3.1 + Confluent Platform 8.3.2
- Kubernetes RHEL 9, containerd 2.3.5
- LDAP auth + RBAC via MDS
- 6 node cluster (1 control-plane, 5 worker)

## Pola Failure Sebelumnya
1. MDS rolebinding tidak ready saat Kafka start → broker gagal auth
2. PVC Pending tanpa wait → pod crashloop
3. Finalizer teardown blocking → namespace stuck Terminating
4. SSSD domain user ditolak → SSH permission denied
5. Containerd registry config hilang → image pull fail

## Yang Harus Direview

### 1. Dependency Order
- Urutan deploy: Kafka → KRaftController → Schema Registry → Connect → ksqlDB → Control Center
- Apakah ada resource yang start sebelum dependency ready?
- Apakah init container/wait logic cukup?

### 2. Constraint Edge Case
- Storage class tersedia?
- Resource quota cukup?
- Network policy blocking?
- Pod security policy/admission controller?
- Certificate expiry?
- Secret rotation?

### 3. Runtime State yang Tidak Terdeteksi dari Kode
- Node pressure (memory/disk/PID)?
- PVC binding latency?
- Service account token propagation?
- CRD ready sebelum CR apply?
- Webhook admission ready?

## Format Output

Untuk setiap temuan, tulis:

```
[SEVERITY: HIGH/MEDIUM/LOW]
Lokasi: <file:line atau step ke-N>
Masalah: <deskripsi singkat>
Dampak: <apa yang terjadi di runtime>
Fix: <langkah konkret>
```

## Plan yang Direview

Rencana revisi siap. Sebelum eksekusi, ada 5 keputusan yang perlu Anda konfirmasi.
Hasil belajar docs
Traefik (setup/kubernetes, api-dashboard, basicauth, serverstransport):
- Entry point standar: web 80 dan websecure 443, plus redirect permanen 80 ke 443.
- Dashboard wajib api.dashboard=true, api.insecure=false, diekspos lewat IngressRoute ke api@internal dengan basicAuth. Port API tidak boleh dibuka publik.
- Backend HTTPS butuh scheme: https pada service IngressRoute dan ServersTransport dengan rootCAs (secret berisi ca.crt) serta serverName per komponen.
- Namespace terpisah, access log, metrics Prometheus, TLS minimum 1.2.
Jenkins (using, pipeline, security, system-administration, troubleshooting):
- Jenkinsfile disimpan di SCM, bukan inline script.
- Build di agent, bukan controller. Saat ini numExecutors=0, sudah benar.
- Credential lewat withCredentials, sh memakai single quote agar secret tidak diinterpolasi Groovy.
- buildDiscarder dan timeout wajib agar build lama tidak menumpuk.
- Backup JENKINS_HOME, master.key dipisah dan tidak ikut backup rutin.
- Security realm dan authorization strategy harus eksplisit. FullControlOnceLoggedIn lemah untuk produksi.
- Reverse proxy butuh JENKINS_URL HTTPS yang benar.
Lingkungan live:
- DNS wildcard *.permata.playground.id mengarah ke 192.168.0.80 (cp-k8s-01).
- Port 80 dan 443 di cp-k8s-01 bebas. kube-proxy mode iptables.
- Traefik sekarang NodePort 32443, pod di cp-k8s-05. Kafka external sudah mengiklankan b0/b1/b2:443.
- Ini yang membuat Kafka client sudah benar, sementara UI masih memakai port kustom.
Gaya runbook referensi: header plus daftar - reference:, Section 0 daftar aset/variabel, blok bash dengan gate # ekspektasi:, komentar maksimal 2 baris, tanpa narasi temuan. Saya akan pakai pola itu dan membuang blok Temuan/Dampak/Perbaikan.
Arsitektur yang akan diterapkan
Area	Keputusan
Traefik	2 replika, Service ClusterIP + externalIPs: [192.168.0.80], port 80/443, redirect HTTP ke HTTPS, access log, metrics
Dashboard	https://traefik.permata.playground.id, basicAuth, api.insecure=false
Backend UI	scheme: https + 4 ServersTransport (rootCAs secret rootca, serverName per komponen)
URL	Semua tanpa port: C3, SR, Connect, ksqlDB, Jenkins, Traefik, Kafka
Jenkins	JENKINS_URL=https://jenkins..., password admin dari .env.permata, pipeline dari SCM lokal, stage functional test
Teardown	Tunggu namespace 600 detik, gagal bila masih ada, hapus Released PV, verifikasi 0
Runbook	v1.7.0, rewrite gaya referensi, temuan terverifikasi menjadi langkah install + gate pencegahan
Urutan eksekusi
1. Backup semua file terdampak ke /home/cflt_adm/backups/confluent-permata/ dengan timestamp. Estimasi 5 menit.
2. Ubah .env.permata, values/traefik-values.yaml, values/jenkins-values.yaml, crs/traefik-routes.yaml.template, scripts/create-secrets.sh, kedua Jenkinsfile, tests/*, assets/images.txt. Estimasi 45 menit.
3. Tulis ulang runbook-confluent-v1.7.0.md dan teardown/teardown-confluent-permata-v1.7.0.md mengikuti RULES.md dan gaya referensi. Estimasi 60 menit.
4. Stage curlimages/curl:8.10.0 ke registry offline dan tambahkan ke images.txt. Estimasi 10 menit.
5. Upgrade Traefik dan Jenkins, buat secret dashboard/rootca, verifikasi 443, redirect 80, dashboard 401/200, Jenkins URL. Estimasi 30 menit.
6. Buat snapshot SCM lokal, update job Jenkins ke Pipeline from SCM, verifikasi hash Jenkinsfile. Estimasi 20 menit.
7. Teardown DELETE, verifikasi namespace dan PV bersih, deploy APPLY dari nol, jalankan 16 functional check. Estimasi 45 sampai 60 menit.
8. Update skill confluent-permata dan versinya, jalankan /verify-permata, laporkan bukti. Commit hanya setelah persetujuan Anda. Estimasi 15 menit.
Total 2,5 sampai 3 jam.
Pertanyaan
1. Mekanisme 443: pakai externalIPs: 192.168.0.80 pada Service Traefik (paling sederhana, 2 replika, tanpa komponen baru), hostPort 443 yang dipin ke cp-k8s-01 (paling langsung, satu titik), atau MetalLB dengan VIP baru seperti 192.168.0.86 plus ubah DNS? Rekomendasi saya: externalIPs untuk sekarang, catat MetalLB sebagai jalur produksi.
2. Autentikasi Jenkins: tetap local admin dengan password baru yang kuat (aman untuk POC, tanpa risiko lockout), atau langsung LDAP/AD memakai group cflt-admins? LDAP butuh akun service svc-cflt-jenkins dan pengujian login sebelum mengunci akses.
3. Sumber pipeline Jenkins: buat bare Git repo lokal di PVC Jenkins dan set job Pipeline script from SCM (sesuai best practice, butuh script sinkronisasi), atau tetap inline script dengan script sinkronisasi wajib? Rekomendasi saya: SCM lokal.
4. Kredensial dashboard Traefik: saya generate user admin dan password acak, simpan di .env.permata (mode 600) dan secret Kubernetes. Setuju, atau Anda ingin username/password tertentu?
5. Rotasi password Jenkins: password admin sekarang tertulis di runbook. Saya ganti dengan JENKINS_ADMIN_PASS di .env.permata dan rotasi password. Setuju?
```

---

## Cara Pakai

1. **Setelah plan selesai** - buka sesi baru dengan model berbeda
2. **Paste prompt di atas** - ganti `[PASTE ISI PLAN DI SINI]` dengan plan lengkap
3. **Terima respons** - tidak perlu follow-up
4. **Bawa catatan ke sesi executor** - fix sebelum implement

---

## Contoh Temuan Review

```
[SEVERITY: HIGH]
Lokasi: Step 3 - Apply Kafka CR
Masalah: Tidak ada wait untuk MDS rolebinding ready
Dampak: Kafka broker gagal start, auth ke MDS ditolak, pod crashloop
Fix: Tambah wait script setelah apply RBAC:
  kubectl wait --for=condition=ready pod -l app=mds --timeout=120s

[SEVERITY: HIGH]
Lokasi: Step 2 - Create PVC
Masalah: Tidak ada check storage class tersedia
Dampak: PVC stuck Pending, Kafka pod tidak schedule
Fix: Tambah pre-flight: kubectl get storageclass longhorn-local

[SEVERITY: MEDIUM]
Lokasi: Teardown script
Masalah: Tidak ada wait finalizer cleared
Dampak: Namespace stuck Terminating, resource leak
Fix: Tambah loop wait: kubectl wait namespace --for=delete --timeout=300s
```

---

## Checklist Reviewer

Sebelum kirim respons, pastikan sudah cek:

- [ ] Urutan deploy masuk akal (stateful sebelum stateless)
- [ ] Wait logic ada untuk resource async (PVC, CRD, webhook)
- [ ] Pre-flight check untuk dependency eksternal (storage, network, cert)
- [ ] Teardown order reverse dari deploy
- [ ] Finalizer handling untuk resource custom
- [ ] Secret/Cert rotation atau expiry handling
- [ ] Resource limit vs capacity cluster
- [ ] Network policy / firewall rule
- [ ] Service account + RBAC propagation delay
- [ ] Image pull policy + registry auth

---

## Anti-Pattern yang Sering Terlewat

1. **"Apply and pray"** - tidak ada wait/verify setelah apply
2. **Assume CRD ready** - padaha CRD install async
3. **Assume PVC bound** - storage class bisa penuh/provisioning lambat
4. **Assume service discoverable** - DNS propagation delay
5. **Assume cert valid** - expiry tidak dicek
6. **Assume node capacity** - quota bisa habis mid-deploy
7. **Teardown sequential** - timeout saat resource banyak, perlu parallel
