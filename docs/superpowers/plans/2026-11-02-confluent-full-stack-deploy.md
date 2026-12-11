# Confluent Full-Stack Deploy Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Perluas `confluent-permata-deploy` Jenkins pipeline dari Kafka/KRaft-only menjadi full-stack (Schema Registry → Connect → ksqlDB → Control Center) dengan anti-affinity untuk semua komponen, plus chaos test 3-cycle dan regression test expansion.

**Architecture:** Deploy pipeline tetap scripted Groovy dengan dua mode (`DEPLOY_CONFIRM=PLAN|APPLY`). Stage baru diurutkan sesuai dependency: Schema Registry (butuh Kafka ready) → Connect (butuh Kafka+SR) → ksqlDB (butuh Kafka+SR) → Control Center (butuh semua). Tiap stage APPLY branch `wait` cluster-ready sebelum lanjut. Teardown sudah menghapus namespace penuh, jadi tidak perlu diubah.

**Tech Stack:** Jenkins 2.580.1 (workflow-cps sandbox), Confluent for Kubernetes 3.3.1 CRDs (`platform.confluent.io/v1beta1`), Kubernetes 1.35.8 K3s, bash/dash POSIX.

**Spec:** `runbook-confluent-permata-v1.4.0.md` (section 5.1-5.4 untuk komponen Confluent), plus keputusan di conversation checkpoint: PLAN=read-only, APPLY=mutasi penuh; `StringParameterDefinition` (JEP-200 bug ChoiceParameterDefinition); komentar shell wajib `#` bukan `//`; anti-affinity pakai label `platform.confluent.io/type`.

## Global Constraints

- Nama resource CFK: `schemaregistry`, `connect`, `ksqldb`, `controlcenter` (single instance per namespace, name literal).
- Namespace Confluent: `confluent-permata`.
- Node pool Kafka: `cp-k8s-02/03/04`. Node Connect: `cp-k8s-05`. Node C3: `cp-k8s-06`.
- Semua CR `podTemplate.spec.affinity` wajib `podAntiAffinity.requiredDuringScheduling` per tipe (`platform.confluent.io/type` label) + `nodeAffinity` pool.
- Semua stage mutasi cluster ter-guard `if (env.DEPLOY_CONFIRM == 'APPLY')`.
- Komentar di dalam `sh '''...'''` wajib `#` bukan `//` (exit 126 dash).
- Dilarang `${!VAR}` bash-only expansion di dalam blok `sh` (tidak POSIX).
- `wait --for=condition=platform.confluent.io/cluster-ready` timeout: Kafka/KRaft 900s; SR/Connect/ksqlDB 600s; C3 900s.
- Job XML di controller memakai `StringParameterDefinition`, bukan `ChoiceParameterDefinition`.

## Review Focus

- Pipeline PLAN tetap read-only bahkan saat cluster penuh ter-deploy (stage tambahan baru tidak mutasi).
- CR dependency order benar: APPLY gaga... Pipeline berhenti (fail-fast), bukan lanjut ke SR padahal Kafka belum cluster-ready.
- pv Retain policy tetap terjaga saat APPLY ulang (PV lama `Released` tidak menblock PV baru).
- Namespace `Terminating` stuck (finalizer CFK di CR) harus dibersihkan oleh teardown sebelum APPLY berikutnya.
- Traefik routes untuk UI SR/C3 tersedia hanya setelah APPLY (bukan di PLAN).

---

### Task 1: Chaos Test Cycle Baseline (existing pipeline)

**Files:**
- Create: `tests/chaos/record_cycle.sh` (helper, snapshot state cluster)
- Test: existing `tests/test_fresh_install_regressions.py` (tetap hijau)

**Interfaces:**
- Consumes: `kubectl`, `confluent-permata-deploy` job (PLAN/APPLY), `confluent-permata-teardown` job (DRY-RUN/DELETE)
- Produces: `chaos-report.md` berisi 3 siklus + verdict PV/namespace/RBAC

- [ ] **Step 1: Snapshot baseline current cluster**

Run: `bash tests/chaos/record_cycle.sh pre-cycle1`
Expected: file `chaos/snapshots/pre-cycle1.txt` berisi: pods+node, pvc+pv binding, secrets, rolebindings, PV reclaim policies, namespace phase.

- [ ] **Step 2: Cycle 1 - teardown DELETE lalu apply APPLY**

Run:
```bash
kubectl -n jenkins exec jenkins-0 -- sh -c 'java -jar /var/jenkins_cache/war/WEB-INF/lib/cli-2.580.1.jar -s http://jenkins:8080/ -auth admin:e5xIMbEuuxuGi8VYoFpbIW build confluent-permata-teardown -p TEARDOWN_CONFIRM=DELETE -s'
kubectl -n jenkins exec jenkins-0 -- sh -c 'java -jar /var/jenkins_cache/war/WEB-INF/lib/cli-2.580.1.jar -s http://jenkins:8080/ -auth admin:e5xIMbEuuxuGi8VYoFpbIW build confluent-permata-deploy -p DEPLOY_CONFIRM=APPLY -s'
```
Expected: exit 0 pada keduanya. `kubectl get ns confluent-permata` setelah DELETE: NotFound. Setelah APPLY: `kraftcontroller RUNNING`, `kafka RUNNING`.

- [ ] **Step 3: Cek red flag**

Run: `bash tests/chaos/record_cycle.sh post-cycle1`
Expected: PV reclaim Retain semua, tidak ada pod CrashLoopBackOff, tidak ada namespace stuck Terminating, tidak ada RBAC orphan di luar namespace confluent-permata, tidak ada PV Released tak terklaim >10.

- [ ] **Step 4: Commit helper chaos**

```bash
git add tests/chaos/record_cycle.sh chaos/
git commit -m "test(chaos): helper snapshot untuk cycle test deploy/teardown"
```

---

### Task 2: Chaos Test Cycle 2 & 3 + Verdict

**Files:**
- Modify: `chaos/chaos-report.md` (append hasil)

- [ ] **Step 1: Cycle 2 - DRY-RUN teardown tidak mengubah state**

Run:
```bash
bash tests/chaos/record_cycle.sh pre-cycle2
kubectl -n jenkins exec jenkins-0 -- sh -c 'java -jar /var/jenkins_cache/war/WEB-INF/lib/cli-2.580.1.jar -s http://jenkins:8080/ -auth admin:e5xIMbEuuxuGi8VYoFpbIW build confluent-permata-teardown -p TEARDOWN_CONFIRM=DRY-RUN -s'
bash tests/chaos/record_cycle.sh post-cycle2
diff chaos/snapshots/pre-cycle2.txt chaos/snapshots/post-cycle2.txt
```
Expected: diff empty (tidak ada perubahan).

- [ ] **Step 2: Cycle 3 - PLAN setelah APPLY penuh**

Run:
```bash
kubectl -n jenkins exec jenkins-0 -- sh -c 'java -jar /var/jenkins_cache/war/WEB-INF/lib/cli-2.580.1.jar -s http://jenkins:8080/ -auth admin:e5xIMbEuuxuGi8VYoFpbIW build confluent-permata-deploy -p DEPLOY_CONFIRM=PLAN -s'
bash tests/chaos/record_cycle.sh post-cycle3
diff chaos/snapshots/post-cycle2.txt chaos/snapshots/post-cycle3.txt
```
Expected: diff empty.

- [ ] **Step 3: Tulis chaos-report.md**

Run: `bash tests/chaos/write_report.sh`
Expected: `chaos/chaos-report.md` berisi 3 siklus, verdict PASS atau FAIL + detail.

- [ ] **Step 4: Commit**

```bash
git add chaos/chaos-report.md
git commit -m "test(chaos): hasil 3 siklus pipeline deploy/teardown"
```

---

### Task 3: Regression Test - Anti-affinity di Semua CR (bukan hanya Kafka/KRaft)

**Files:**
- Modify: `tests/test_fresh_install_regressions.py`
- Modify: `crs/confluent-components.yaml.template`

**Interfaces:**
- Consumes: template `confluent-components.yaml.template`
- Produces: `podAntiAffinity` per 4 komponen (Connect, SchemaRegistry, KsqlDB, ControlCenter)

- [ ] **Step 1: Tulis failing test**

Tambah ke `FreshInstallRegressionTests`:
```python
def test_confluent_components_have_pod_anti_affinity(self):
    tpl = (ROOT / "crs/confluent-components.yaml.template").read_text()
    kinds = ["Connect", "SchemaRegistry", "KsqlDB", "ControlCenter"]
    for k in kinds:
        # minimal 1 podAntiAffinity per kind
        block = self._extract_kind_block(tpl, k)
        self.assertIn("podAntiAffinity", block, f"{k} tidak punya podAntiAffinity")
        self.assertIn("topologyKey: kubernetes.io/hostname", block)
        self.assertIn("requiredDuringSchedulingIgnoredDuringExecution", block)

@staticmethod
def _extract_kind_block(yaml_text, kind):
    import re
    blocks = re.split(r"^---\s*$", yaml_text, flags=re.M)
    for b in blocks:
        if re.search(rf"^kind:\s*{kind}\s*$", b, flags=re.M):
            return b
    raise AssertionError(f"kind {kind} tidak ditemukan")
```

- [ ] **Step 2: Jalankan test - expected FAIL**

Run: `python3 -m unittest tests.test_fresh_install_regressions.FreshInstallRegressionTests.test_confluent_components_have_pod_anti_affinity -v`
Expected: FAIL dengan pesan "Connect tidak punya podAntiAffinity".

- [ ] **Step 3: Edit template, tambah podAntiAffinity per kind**

Untuk `kind: Connect`, `SchemaRegistry`, `KsqlDB`, `ControlCenter` - ganti blok `affinity:` menjadi:
```yaml
    affinity:
      podAntiAffinity:
        requiredDuringSchedulingIgnoredDuringExecution:
          - labelSelector:
              matchExpressions:
                - key: platform.confluent.io/type
                  operator: In
                  values:
                    - <lowercase kind, tanpa "ControlCenter"→"controlcenter">
            topologyKey: kubernetes.io/hostname
      nodeAffinity:
        # ... (blok existing dipertahankan)
```

- [ ] **Step 4: Regenerasi CR**

Run: `bash scripts/generate-crs.sh`
Expected: `grep -c podAntiAffinity crs/confluent-components.yaml` = 4.

- [ ] **Step 5: Test PASS**

Run: `python3 -m unittest tests.test_fresh_install_regressions.FreshInstallRegressionTests.test_confluent_components_have_pod_anti_affinity -v`
Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add crs/confluent-components.yaml.template crs/confluent-components.yaml tests/test_fresh_install_regressions.py
git commit -m "fix(crs): tambah podAntiAffinity untuk Connect/SR/ksqlDB/C3"
```

---

### Task 4: Pipeline Stage Schema Registry

**Files:**
- Modify: `jenkins/Jenkinsfile`

**Interfaces:**
- Consumes: `crs/schema-registry.yaml` baru
- Produces: stage 'Schema Registry' setelah Kafka + KRaft

- [ ] **Step 1: Failing test: Jenkinsfile punya stage Schema Registry**

```python
def test_jenkinsfile_has_schema_registry_stage(self):
    pipeline = (ROOT / "jenkins/Jenkinsfile").read_text()
    self.assertIn("stage('Schema Registry')", pipeline)
    # guard APPLY
    body = self._stage_body(pipeline, "Schema Registry")
    self.assertIn("DEPLOY_CONFIRM == 'APPLY'", body)
    self.assertIn("schemaregistry/schemaregistry", body)
```

- [ ] **Step 2: FAIL - stage belum ada**

- [ ] **Step 3: Tambah stage setelah 'Kafka + KRaft' (sebelum 'Validasi')**

```groovy
      stage('Schema Registry') {
        if (env.DEPLOY_CONFIRM == 'APPLY') {
          sh '''
            . /home/cflt_adm/projects/confluent-permata/.env.permata
            SR=/home/cflt_adm/projects/confluent-permata/crs/schema-registry.yaml
            [ -f "${SR}" ] || { echo "GAGAL: ${SR} tidak ada"; exit 1; }
            kubectl apply -f "${SR}"
            kubectl -n "${NAMESPACE}" wait --for=condition=platform.confluent.io/cluster-ready schemaregistry/schemaregistry --timeout=600s
            echo "Schema Registry siap"
          '''
        } else {
          sh '''
            . /home/cflt_adm/projects/confluent-permata/.env.permata
            SR=/home/cflt_adm/projects/confluent-permata/crs/schema-registry.yaml
            [ -f "${SR}" ] || { echo "GAGAL PLAN: ${SR} belum dihasilkan"; exit 1; }
            if kubectl get crd schemaregustries.kafka.confluent.io >/dev/null 2>&1; then
              kubectl apply -f "${SR}" --dry-run=server
            else
              kubectl apply -f "${SR}" --dry-run=client
            fi
            echo "MODE PLAN: Schema Registry CR lolos validasi, tidak di-apply"
          '''
        }
      }
```

- [ ] **Step 4: PASS + commit**

```bash
git add jenkins/Jenkinsfile tests/test_fresh_install_regressions.py
git commit -m "feat(jenkins): stage Schema Registry ter-guard APPLY"
```

---

### Task 5: Extract schema-registry CR dari confluent-components.yaml ke file sendiri

**Files:**
- Create: `crs/schema-registry.yaml.template` (pindahkan block dari confluent-components)
- Modify: `scripts/generate-crs.sh` (tambah ke list template)
- Modify: `crs/confluent-components.yaml.template` (hapus block SR)
- Delete then recreate: `crs/confluent-components.yaml`

**Interfaces:**
- Consumes: template existing
- Produces: file `crs/schema-registry.yaml` hasil render, `confluent-components.yaml` hanya Connect/ksqlDB/C3

- [ ] **Step 1: Test baru**

```python
def test_generate_crs_emits_schema_registry_separately(self):
    script = (ROOT / "scripts/generate-crs.sh").read_text()
    self.assertIn("schema-registry", script)
    # confluent-components.yaml tidak boleh ada SchemaRegistry lagi
    tpl = (ROOT / "crs/confluent-components.yaml.template").read_text()
    self.assertNotIn("kind: SchemaRegistry", tpl)
```

- [ ] **Step 2: FAIL, lalu split template + update script + generate ulang**

- [ ] **Step 3: Run test PASS**

- [ ] **Step 4: Commit**

---

### Task 6: Stage Connect + ksqlDB + Control Center

Mirip Task 4, urutan: Connect (butuh SR), ksqlDB (butuh SR), C3 (butuh semua). CR terpisah per komponen (Task 5 pola).

- [ ] Step 1: Test `test_jenkinsfile_has_component_stages` cek 4 stage baru
- [ ] Step 2: FAIL
- [ ] Step 3: Split template confluent-components jadi 3 file: connect.yaml.template, ksqldb.yaml.template, controlcenter.yaml.template. Update generate-crs.sh list.
- [ ] Step 4: Tambah 3 stage APPLY-plan di Jenkinsfile (pola sama Task 4)
- [ ] Step 5: PASS + commit

---

### Task 7: Update Teardown untuk CR Pisah

Teardown perlu hapus CR per jenis (schemaregistry/connect/ksqldb/controlcenter), bukan hanya kafka+kraftcontroller.

- [ ] Step 1: Test `test_teardown_removes_all_confluent_cr_types`
- [ ] Step 2: FAIL
- [ ] Step 3: Update `jenkins/Jenkinsfile-confluent-permata-teardown` hapus `kubectl -n X delete connect/ksqldb/schemaregistry/controlcenter` sebelum delete namespace
- [ ] Step 4: PASS + commit

---

### Task 8: Re-sync PVC Aset + Run Full Pipeline

Deploy pipeline tidak akan lihat CR baru sampai aset di PVC `confluent-project` di-refresh.

- [ ] Step 1: Staging ulang (`tar | kubectl exec -i project-stager-perm`)
- [ ] Step 2: Update `update-job` confluent-permata-deploy & teardown via CLI `update-job`
- [ ] Step 3: Trigger teardown DELETE
- [ ] Step 4: Trigger deploy APPLY
- [ ] Step 5: Verify 4 CR baru READY, pods tersebar, endpoint HTTP reachable
- [ ] Step 6: Commit `crs/*.yaml` hasil render + `jenkins/config-jobs.md`

---

### Task 9: Regression Test - PLAN Zero Side Effect (Cluster Penuh)

- [ ] Step 1: Test snapshot `kubectl get all,crd-instances -n confluent-permata` sebelum-sesudah PLAN
- [ ] Step 2: FAIL kalau pipeline PLAN mengubah resource
- [ ] Step 3: Fix kalau ada
- [ ] Step 4: PASS + commit

---

### Task 10: Runbook v1.5.0 + Documentation

Update `runbook-confluent-permata-v1.4.0.md` jadi v1.5.0 dengan section 5.2-5.4 memakai pipeline bukan `kubectl apply` manual.

- [ ] Step 1: Buat `runbook-confluent-permata-v1.5.0.md`
- [ ] Step 2: Rename file lama → deprecated marker
- [ ] Step 3: Update tests reference
- [ ] Step 4: Commit

---

### Task 11: Final Verification Loop

- [ ] Step 1: `python3 -m unittest tests.test_fresh_install_regressions` - semua hijau
- [ ] Step 2: PLAN → cluster tidak berubah
- [ ] Step 3: Teardown DELETE → namespace gone
- [ ] Step 4: APPLY → semua component RUNNING, pod spread, traefik routes 200
- [ ] Step 5: Commit final + chaos report

---
