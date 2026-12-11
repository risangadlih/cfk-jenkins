# Confluent Permata: Path Correction & Pipeline Fix

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Perbaiki seluruh path `/home/cflt_adm/confluent-permata` di project yang sudah berpindah ke `/home/cflt_adm/projects/confluent-permata`, dan perbaiki Jenkinsfile agar sinkron dengan runbook.

**Architecture:** Sedikit berkas yang perlu diubah - satu sed global di seluruh repo project, lalu koreksi manual di dua tempat yang membutuhkan konteks lebih (Jenkinsfile comments dan .env permata header). Tidak ada kode baru.

**Tech Stack:** Bash sed, grep, shell. Project: Confluent Platform on Kubernetes via CFK.

**Spec:** Runbook v1.3.3, CRs, scripts, teardown, Jenkinsfile. Semua harus menunjuk ke root project baru.

## Global Constraints

- Jangan ubah path ekternal seperti `wins-svr.playground.id`, `lb-svr.playground.id`, atau path cluster lain.
- `.env.permata` sudah punya `INGRESS_VIP=192.168.0.80`; jangan hapus atau ganti isinya.
- Simpan backup sebelum mengubah berkas apa pun.
- Setiap perubahan divalidasi dengan grep sebelum commit.
- Bahasa Indonesia teknis, tanpa filler.

## Review Focus

- Path eksternal (`wins-svr`, `lb-svr`, `playground.id`) jangan berubah.
- .env.permata `INGRESS_VIP` tetap ada dan tidak berubah nilainya.
- Jenkinsfile header comment harus update path-nya.
- crs/*.yaml tidak boleh dirusak struktur YAML-nya.
- Teardown script hapus daftar secret masih konsisten dengan create-secrets.sh baru.

---

### Task 1: Backup semua berkas yang akan diubah

**Files:**
- Create: none (backup ke `/home/cflt_adm/backup_20261029_<timestamp>/`)
- Modify: none

- [ ] **Step 1: Buat timestamp dan backup**

```bash
TS=$(date +%Y%m%d_%H%M%S)
BACKUP="/home/cflt_adm/backup_pathfix_${TS}"
mkdir -p "$BACKUP"
cp /home/cflt_adm/projects/confluent-permata/scripts/create-certs.sh "$BACKUP/"
cp /home/cflt_adm/projects/confluent-permata/scripts/create-secrets.sh "$BACKUP/"
cp /home/cflt_adm/projects/confluent-permata/runbook-confluent-permata-v1.3.3.md "$BACKUP/"
cp /home/cflt_adm/projects/confluent-permata/jenkins/Jenkinsfile "$BACKUP/"
cp /home/cflt_adm/projects/confluent-permata/.env.permata "$BACKUP/"
cp /home/cflt_adm/projects/confluent-permata/teardown/teardown-confluent-permata-v1.3.2.md "$BACKUP/"
echo "backup=$BACKUP"
```

- [ ] **Step 2: Verifikasi backup lengkap**

```bash
ls -la /home/cflt_adm/backup_pathfix_*/
# ekspektasi: 6 berkas tercetak
```

---

### Task 2: Ganti path root di seluruh runbook, scripts, teardown

**Files:**
- Modify: `scripts/create-certs.sh`
- Modify: `scripts/create-secrets.sh`
- Modify: `runbook-confluent-permata-v1.3.3.md`
- Modify: `teardown/teardown-confluent-permata-v1.3.2.md`

**Interfaces:**
- Consumes: none
- Produces: semua path `/home/cflt_adm/confluent-permata` → `/home/cflt_adm/projects/confluent-permata` di berkas di atas

- [ ] **Step 1: Ganti path di scripts**

```bash
sed -i 's|/home/cflt_adm/confluent-permata|/home/cflt_adm/projects/confluent-permata|g' \
  /home/cflt_adm/projects/confluent-permata/scripts/create-certs.sh \
  /home/cflt_adm/projects/confluent-permata/scripts/create-secrets.sh
```

- [ ] **Step 2: Ganti path di runbook**

```bash
sed -i 's|/home/cflt_adm/confluent-permata|/home/cflt_adm/projects/confluent-permata|g' \
  /home/cflt_adm/projects/confluent-permata/runbook-confluent-permata-v1.3.3.md \
  /home/cflt_adm/projects/confluent-permata/teardown/teardown-confluent-permata-v1.3.2.md
```

- [ ] **Step 3: Verifikasi tidak ada path lama tersisa di runbook/scripts/teardown**

```bash
grep -rn '/home/cflt_adm/confluent-permata' \
  /home/cflt_adm/projects/confluent-permata/scripts/ \
  /home/cflt_adm/projects/confluent-permata/runbook-confluent-permata-v1.3.3.md \
  /home/cflt_adm/projects/confluent-permata/teardown/ \
  || echo "BERSIH: tidak ada path lama"
```

- [ ] **Step 4: Validasi syntax shell scripts**

```bash
bash -n /home/cflt_adm/projects/confluent-permata/scripts/create-certs.sh && echo "certs: OK"
bash -n /home/cflt_adm/projects/confluent-permata/scripts/create-secrets.sh && echo "secrets: OK"
```

- [ ] **Step 5: Commit**

```bash
git add scripts/ runbook-confluent-permata-v1.3.3.md teardown/
git commit -m "fix: replace /home/cflt_adm/confluent-permata with projects/ path"
```

---

### Task 3: Perbaiki comment header Jenkinsfile

**Files:**
- Modify: `jenkins/Jenkinsfile`

**Interfaces:**
- Consumes: path baru dari Task 2
- Produces: Jenkinsfile comment header merujuk path proyek baru

- [ ] **Step 1: Update comment baris 7**

```bash
sed -i 's|/home/cflt_adm/confluent-permata/assets/|/home/cflt_adm/projects/confluent-permata/assets/|g' \
  /home/cflt_adm/projects/confluent-permata/jenkins/Jenkinsfile
```

- [ ] **Step 2: Verifikasi comment header**

```bash
head -8 /home/cflt_adm/projects/confluent-permata/jenkins/Jenkinsfile
# ekspektasi: baris 7 menunjuk /home/cflt_adm/projects/confluent-permata/assets/
```

- [ ] **Step 3: Commit**

```bash
git add jenkins/Jenkinsfile
git commit -m "fix: update Jenkinsfile comment header path"
```

---

### Task 4: Perbaiki comment header .env.permata

**Files:**
- Modify: `.env.permata`

**Interfaces:**
- Consumes: path baru dari Task 2
- Produces: comment header merujuk path proyek baru

- [ ] **Step 1: Update comment baris 2**

```bash
sed -i 's|/home/cflt_adm/confluent-permata|/home/cflt_adm/projects/confluent-permata|g' \
  /home/cflt_adm/projects/confluent-permata/.env.permata
```

- [ ] **Step 2: Verifikasi INGRESS_VIP masih ada dan belum berubah**

```bash
grep 'INGRESS_VIP' /home/cflt_adm/projects/confluent-permata/.env.permata
# ekspektasi: export INGRESS_VIP=192.168.0.80
```

- [ ] **Step 3: Verifikasi tidak ada path lama tersisa**

```bash
grep '/home/cflt_adm/confluent-permata' /home/cflt_adm/projects/confluent-permata/.env.permata || echo "BERSIH"
```

- [ ] **Step 4: Commit**

```bash
git add .env.permata
git commit -m "fix: update .env permata comment header path"
```

---

### Task 5: Final validation seluruh path

**Files:**
- Read-only: semua file di project

**Interfaces:**
- Consumes: hasil Task 2-4
- Produces: laporan akhir semua path sudah benar

- [ ] **Step 1: Cek path lama di seluruh project**

```bash
grep -rn '/home/cflt_adm/confluent-permata' \
  /home/cflt_adm/projects/confluent-permata \
  --include='*.sh' --include='*.md' --include='*.yaml' --include='*.yml' \
  --include='Jenkinsfile' --include='.env*' \
  | grep -v '/backup_' || echo "BERSIH: tidak ada path lama di seluruh project"
```

- [ ] **Step 2: Verifikasi semua path baru ada di filesystem**

```bash
python3 - <<'PY'
import re, glob
from pathlib import Path
root = Path('/home/cflt_adm/projects/confluent-permata')
for fpath in sorted(root.rglob('*')):
    if fpath.is_dir() or 'backup' in str(fpath):
        continue
    text = fpath.read_text(errors='ignore')
    for raw in re.findall(r'(?<![A-Za-z0-9])(/home/cflt_adm/[^\s`"\'<>]+)', text):
        val = raw.rstrip('.,:;)')
        if 'backup' in val:
            continue
        actual = val.replace('/home/cflt_adm/confluent-permata', str(root), 1)
        matches = glob.glob(actual)
        if not matches:
            print(f"MISSING {fpath.name}:{val}")
print("DONE")
PY
```

- [ ] **Step 3: Verifikasi syntax semua script**

```bash
bash -n /home/cflt_adm/projects/confluent-permata/scripts/create-certs.sh && echo "certs: OK"
bash -n /home/cflt_adm/projects/confluent-permata/scripts/create-secrets.sh && echo "secrets: OK"
```

- [ ] **Step 4: Commit semua perubahan tersisa**

```bash
git add -A
git status
git commit -m "fix: complete path correction for project move"
```

---

### Task 6: Ringkasan perubahan

**Files:**
- Read-only

- [ ] **Step 1: Tampilkan diff final**

```bash
git log --oneline -5
git diff HEAD~4 --stat
```

- [ ] **Step 2: Konfirmasi berkas terubah**

```bash
git diff --name-only HEAD~4
# ekspektasi: create-certs.sh, create-secrets.sh, runbook, teardown, Jenkinsfile, .env.permata
```
