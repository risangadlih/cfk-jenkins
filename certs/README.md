# Sertifikat TLS

Direktori ini untuk artefak lokal. Isi tidak di-commit.

Mode `external-pki`: sertifikat diajukan ke PKI. Alur:

1. `scripts/create-csr.sh` membuat `certs/<DOMAIN>.key`, `certs/<DOMAIN>.csr`, `certs/<DOMAIN>.cnf`.
2. Kirim CSR ke PKI.
3. Terima tiga file: `fullchain.pem`, `cacerts.pem`, `privkey.pem`.
4. Platform membuat Secret Kubernetes per komponen.
5. `scripts/verify-pki.sh` memeriksa Secret dan rantai sertifikat.

Root CA private key tidak boleh ada di repo, Jenkins, atau cluster. `cacerts.pem` hanya berisi sertifikat publik.

Mode `lab-ca`: hanya untuk lab. `scripts/create-certs.sh` menandatangani leaf dengan root CA lab.

Jangan commit `*.crt`, `*.key`, `*.csr`, atau `*.cnf`.
