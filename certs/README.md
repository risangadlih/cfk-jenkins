# Sertifikat TLS

Direktori ini untuk artefak PKI. Isi tidak di-commit.

Alur:

1. Untuk lab, `scripts/create-csr.sh` (opsional) membuat `certs/<DOMAIN>.key`, `certs/<DOMAIN>.csr`, `certs/<DOMAIN>.cnf`.
2. Kirim CSR ke PKI.
3. Terima tiga file: `fullchain.pem`, `cacerts.pem`, `privkey.pem`. Simpan sebagai Jenkins Secret file credential `dev-pki-fullchain`, `dev-pki-privkey`, `dev-pki-cacerts`, bukan di repo.
4. Pipeline mengekspornya sebagai `CERT_FULLCHAIN`, `CERT_PRIVKEY`, `CERT_CACERTS`. `scripts/create-secrets.sh` membuat Secret Kubernetes dari path itu.
5. Job deploy mode APPLY menjalankan `scripts/verify-pki.sh` untuk memeriksa Secret dan rantai sertifikat.
6. Untuk pemakaian manual, simpan file di `certs/`; direktori itu di-ignore Git.

Root CA private key tidak boleh ada di repo, Jenkins, atau cluster. `cacerts.pem` hanya berisi sertifikat publik.

Jangan commit `*.crt`, `*.key`, `*.csr`, atau `*.cnf`.
