# Sertifikat TLS

Direktori ini hanya menyimpan README. Sertifikat dan private key tidak masuk git.

Isi direktori dibuat oleh `scripts/create-certs.sh` memakai `env/.env.dev`. Untuk dev, CA dan sertifikat dibuat lokal. Saat implementasi di permata, ganti dengan CA korporat sesuai kebutuhan.

Syarat sertifikat mengikuti dokumentasi Confluent:
- https://docs.confluent.io/operator/3.3/co-security.html
- https://docs.confluent.io/platform/8.3/security/security_tutorial.html

Jangan commit `*.crt`, `*.key`, atau `*.csr`.
