# Sertifikat TLS

Direktori ini untuk artefak PKI. Isi tidak di-commit.

Alur:

1. `scripts/create-csr.sh` membuat `certs/<DOMAIN>.key`, `certs/<DOMAIN>.csr`, `certs/<DOMAIN>.cnf`.
2. Kirim CSR ke PKI.
3. Terima tiga file: `fullchain.pem`, `cacerts.pem`, `privkey.pem`, simpan di `certs/`.
4. `scripts/create-secrets.sh` membuat Secret Kubernetes dari tiga file itu.
5. `scripts/verify-pki.sh` memeriksa Secret dan rantai sertifikat.

Root CA private key tidak boleh ada di repo, Jenkins, atau cluster. `cacerts.pem` hanya berisi sertifikat publik.

Jangan commit `*.crt`, `*.key`, `*.csr`, atau `*.cnf`.
