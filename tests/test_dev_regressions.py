"""Regresi branch dev: hanya konten dev, tanpa konten lab."""
import re
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RUNBOOK = ROOT / "docs/runbook-confluent-dev-v0.11.5.md"

HAPUS = [
    "runbook-confluent-v2.12.0.md",
    ".env.permata.example",
    ".env.permata",
    "teardown",
    "docs/BACKUP.md",
    "docs/FLOW-END-TO-END.md",
    "docs/PANDUAN-HANDOVER.md",
    "docs/SKILL-USAGE.md",
    "docs/plan-review-prompt.md",
    "docs/superpowers",
    "values/jenkins-values.yaml",
    "values/permata-config.env",
    "jenkins/Jenkinsfile-infra-permata-deploy",
    "jenkins/Jenkinsfile-infra-permata-teardown",
    "scripts/bootstrap-jenkins.sh",
    "scripts/setup-jenkins-jobs.sh",
    "scripts/jenkins-build.sh",
    "scripts/generate-monitoring-dashboards.py",
    "scripts/manual",
    "tests/test_fresh_install_regressions.py",
]


class DevRegressionTests(unittest.TestCase):
    def test_runbook_version_sesuai_nama_berkas(self):
        t = RUNBOOK.read_text()
        self.assertTrue(RUNBOOK.name.endswith("v0.11.5.md"), RUNBOOK.name)
        self.assertIn("# Runbook Confluent Dev: v0.11.5", t)

    def test_versioning_dan_backup_runbook(self):
        aktif = sorted(p.name for p in (ROOT / "docs").glob("runbook-confluent-dev-v*.md"))
        self.assertEqual(aktif, ["runbook-confluent-dev-v0.11.5.md"])
        backup = ROOT / "docs" / "backup-runbook"
        self.assertTrue(backup.is_dir())
        self.assertTrue(any(backup.glob("runbook-confluent-dev-v0.11.4.md-*")))
        gi = (ROOT / ".gitignore").read_text()
        self.assertIn("backup-*/", gi)

    def test_penjelasan_file_pki(self):
        t = (ROOT / "docs/runbook-confluent-dev-v0.11.5.md").read_text()
        self.assertIn("`fullchain.pem` berisi sertifikat server lalu sertifikat intermediate CA", t)
        self.assertIn("`cacerts.pem` berisi sertifikat root CA", t)
        self.assertIn("`privkey.pem` adalah private key pasangan `fullchain.pem`", t)
        self.assertIn("tidak dikirim ke PKI", t)

    def test_pki_files_tidak_ikut_repo(self):
        gi = (ROOT / ".gitignore").read_text()
        for f in ("fullchain.pem", "cacerts.pem", "privkey.pem"):
            self.assertNotIn(f"!certs/{f}", gi)
        # cek git agar tak hanya asumsi teks
        import subprocess
        tracked = subprocess.run(
            ["git","ls-files","certs/"], cwd=ROOT, capture_output=True, text=True).stdout.splitlines()
        for f in ("certs/fullchain.pem","certs/cacerts.pem","certs/privkey.pem"):
            self.assertNotIn(f, tracked, f)
        self.assertNotIn("certs/rootca.key", tracked, "root CA key harus tetap di-ignore")
        for name in ("Jenkinsfile-traefik-dev-deploy", "Jenkinsfile-confluent-dev-deploy",
                     "Jenkinsfile-confluent-pre-deployment-checklist"):
            t = (ROOT / "jenkins" / name).read_text()
            self.assertIn("dev-pki-fullchain", t, name)
            self.assertIn("dev-pki-privkey", t, name)
            self.assertNotIn("certs/traefik-wildcard", t, name)
        self.assertIn("dev-pki-cacerts", RUNBOOK.read_text())

    def test_traefik_tls_ownership(self):
        t = RUNBOOK.read_text()
        self.assertIn("`create-secrets.sh` membuat Secret TLS dengan prefix `-tls` untuk enam komponen", t)
        self.assertNotIn("salinan `traefik-tls` di `jenkins`", t)
        self.assertNotIn("JENKINS_NAMESPACE", t)
        tr = (ROOT / "jenkins/Jenkinsfile-traefik-dev-deploy").read_text()
        self.assertNotIn("JENKINS_NAMESPACE", tr)
        self.assertNotIn("create secret tls traefik-tls", tr.replace("kubectl -n \"${TRAEFIK_NAMESPACE}\" create secret tls traefik-tls", ""))
        self.assertIn("dev-pki-fullchain", tr)
        self.assertIn('--cert="${CERT_FULLCHAIN}" --key="${CERT_PRIVKEY}"', tr)
        self.assertNotIn("traefik-wildcard", tr)
        tv = (ROOT / "values/traefik-values.yaml").read_text()
        self.assertIn("namespaces:", tv)
        self.assertNotIn("- ${TRAEFIK_NAMESPACE}", tv)
        self.assertIn("- ${NAMESPACE}", tv)
        self.assertNotIn("MONITORING_NAMESPACE", tv)
        self.assertEqual(tv.count("- ${NAMESPACE}"), 1, "namespace bersama tidak boleh duplikat")
        self.assertNotIn("MONITORING_NAMESPACE", tr)
        self.assertNotIn("JENKINS_NAMESPACE", (ROOT / "scripts/create-secrets.sh").read_text())
        self.assertNotIn("JENKINS_NAMESPACE", (ROOT / "scripts/generate-crds.sh").read_text())
        self.assertNotIn("JENKINS_NAMESPACE", (ROOT / "env/.env.dev.template").read_text())
        self.assertNotIn("JENKINS_NAMESPACE", (ROOT / "jenkins/Jenkinsfile-confluent-dev-deploy").read_text())
        self.assertNotIn("jenkins", [h for h in (ROOT / "jenkins/Jenkinsfile-confluent-dev-functional-testing").read_text().split("for H in ")[1].split(";")[0].split()])
        self.assertFalse((ROOT / "scripts/deploy-monitoring.sh").exists())
        csr = (ROOT / "scripts/create-csr.sh").read_text()
        self.assertNotIn("restproxy", csr)
        self.assertIn("2>/dev/null", (ROOT / "scripts/verify-pki.sh").read_text())

    def test_checker_lulus(self):
        r = subprocess.run(["python3", "scripts/check-runbook-structure.py", str(RUNBOOK.relative_to(ROOT))],
                           cwd=ROOT, capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)

    def test_konten_lab_tidak_ada(self):
        for p in HAPUS:
            self.assertFalse((ROOT / p).exists(), f"{p} tidak boleh ada di dev")

    def test_crds_hanya_template(self):
        out = subprocess.run(["git", "ls-files", "crds"], cwd=ROOT,
                             capture_output=True, text=True).stdout.splitlines()
        self.assertTrue(out, "crds kosong")
        for f in out:
            self.assertTrue(f.endswith(".template") or f.endswith("README.md"), f)
        lokal = [f.name for f in (ROOT / "crds").glob("*.yaml")]
        for f in lokal:
            self.assertTrue((ROOT / "crds" / f).exists(), f)

    def test_env_template_dev(self):
        t = (ROOT / "env/.env.dev.template").read_text()
        for k in ("NAMESPACE=epslog", "DOMAIN=epslog.playground.id",
                  "INGRESS_VIP=192.168.0.81", "TRAEFIK_NAMESPACE=epslog",
                  "PKI_CN=cp-k8s-01.playground.id",
                  "KAFKA_NODE_3=cp-k8s-05.playground.id",
                  "PKI_COMPONENTS=\"kafka kraftcontroller schemaregistry connect ksqldb controlcenter restproxy\""):
            self.assertIn(f"export {k}", t, k)
        self.assertFalse((ROOT / "env/.env.dev.example").exists())
        self.assertFalse((ROOT / "env/.env.dev").exists(), "env nyata tidak masuk git")

    def test_images_hanya_dev(self):
        t = (ROOT / "assets/images.txt").read_text()
        wajib = ["cp-server:8.3.2", "cp-server-connect:8.3.2", "cp-schema-registry:8.3.2",
                 "cp-ksqldb-server:8.3.2", "cp-enterprise-control-center-next-gen:2.6.1",
                 "confluent-operator:0.1718.99", "confluent-init-container:3.3.1",
                 "confluent-observer-container:3.3.1", "inbound-agent:3398.v6017b_7079644-1-jdk21",
                 "library/traefik:v3.7.13", "cp-enterprise-prometheus:2.6.1",
                 "cp-enterprise-alertmanager:2.6.1", "curl:8.10.0"]
        for i in wajib:
            self.assertIn(i, t, i)
        for i in ("kube-apiserver", "calico", "local-path-provisioner", "coredns",
                  "cert-manager", "bats", "prometheus:v3.16.0", "grafana:12.3.1",
                  "busybox"):
            self.assertNotIn(i, t, i)

    def test_jenkinsfile_dev(self):
        dep = (ROOT / "jenkins/Jenkinsfile-traefik-dev-deploy").read_text()
        tea = (ROOT / "jenkins/Jenkinsfile-traefik-dev-teardown").read_text()
        self.assertIn("TRAEFIK_CONFIRM", dep)
        self.assertIn("TRAEFIK_TEARDOWN_CONFIRM", tea)
        self.assertIn("dev-secrets-env", dep)
        self.assertIn("traefik-41.7.1.tgz", dep)
        self.assertIn("dev-pki-fullchain", dep)
        self.assertIn("traefik-dashboard-auth", dep)
        vals = (ROOT / "values/traefik-values.yaml").read_text()
        self.assertIn("matchRule: Host(`traefik-dev.${DOMAIN}`)", vals)
        self.assertNotIn("matchRule: Host(`traefik.${DOMAIN}`)", vals)
        man = (ROOT / "assets/tools.sha256").read_text()
        for f in ("kubectl", "jq", "envsubst"):
            self.assertIn(f, man)
        for gone in ("unzip", "libjq.so.1", "libonig.so.5"):
            self.assertNotIn(gone, man)
        self.assertIn("verify-pvc-tools.sh", dep)
        self.assertNotIn("fetch_tool", dep)
        self.assertNotIn("/repository/raw-hosted/tools/", dep)
        self.assertIn("helm uninstall traefik", tea)
        self.assertIn("--atomic --wait", dep)
        self.assertIn("--dry-run=server", dep)
        tv = (ROOT / "values/traefik-values.yaml").read_text()
        self.assertIn("registry: ${REGISTRY}", tv)
        self.assertIn("repository: traefik", tv)
        self.assertIn("${REGISTRY}", dep)
        self.assertNotIn('NS="${TEARDOWN_NS', tea)
        self.assertIn("TEARDOWN_NS tidak didukung", tea)
        rb = (ROOT / "docs/runbook-confluent-dev-v0.11.5.md").read_text()
        self.assertNotIn("TEARDOWN_NS:-", rb)
        self.assertIn("Job menolak `TEARDOWN_NS`", rb)
        dep2 = (ROOT / "jenkins/Jenkinsfile-confluent-dev-deploy").read_text()
        self.assertIn("crds/test-client.yaml.template", dep2)
        self.assertNotIn("crds/test-client.yaml\n", dep2)
        self.assertFalse((ROOT / "jenkins/Jenkinsfile-confluent-dev-monitoring-deploy").exists())
        self.assertFalse((ROOT / "jenkins/Jenkinsfile-confluent-dev-monitoring-teardown").exists())

    def test_traefik_teardown_target_terkunci(self):
        t = (ROOT / "jenkins/Jenkinsfile-traefik-dev-teardown").read_text()
        self.assertIn("set -euo pipefail", t)
        self.assertIn('NS="${TRAEFIK_NAMESPACE:-}"', t)
        self.assertIn('case "${NS}" in', t)
        self.assertIn("epslog) ;;", t)
        self.assertIn("target teardown harus epslog", t)
        self.assertIn('NAMESPACE harus sama dengan TRAEFIK_NAMESPACE', t)
        self.assertIn("TEARDOWN_NS tidak didukung", t)
        self.assertNotIn("helm list -n \"${NS}\" -q 2>/dev/null || true", t)
        self.assertIn("helm uninstall traefik -n \"${NS}\" --wait --timeout 5m", t)
        self.assertIn("traefik-${NS}", t)
        self.assertIn("clusterrolebinding", t)
        self.assertIn("NotFound", t)
        self.assertIn("VERIFIKASI TEARDOWN TRAEFIK DEV SELESAI", t)

    def test_namespace_traefik_shared_epslog(self):
        env = (ROOT / "env/.env.dev.template").read_text()
        self.assertIn("export NAMESPACE=epslog", env)
        self.assertIn("export TRAEFIK_NAMESPACE=epslog", env)
        dep = (ROOT / "jenkins/Jenkinsfile-traefik-dev-deploy").read_text()
        self.assertIn("TRAEFIK_NAMESPACE harus epslog", dep)
        self.assertIn("TRAEFIK_NAMESPACE (${TRAEFIK_NAMESPACE}) harus sama dengan NAMESPACE", dep)
        self.assertIn('grep -xc "      - ${NAMESPACE}"', dep)
        tea = (ROOT / "jenkins/Jenkinsfile-traefik-dev-teardown").read_text()
        self.assertIn("(dependensi masih ada)", tea)
        self.assertIn("doesn't have a resource type", tea)
        self.assertIn("$2==\"Helm\" && $3==\"traefik\"", tea)
        self.assertIn("confluentrolebinding", tea)
        self.assertIn("kafkas.platform.confluent.io", tea)
        cte = (ROOT / "jenkins/Jenkinsfile-confluent-dev-teardown").read_text()
        for name in ("kafka-bootstrap-tcp", "kafka-0-tcp", "controlcenter-http",
                     "controlcenter-transport", "kafka-bootstrap"):
            self.assertIn(name, cte, name)
        self.assertNotIn("traefik-tls", cte)
        self.assertNotIn("local-registry", cte)
        self.assertIn("SHARED_TRAEFIK", cte)
        self.assertIn("Namespace ${NAMESPACE} dipertahankan: release Traefik masih terpasang.", cte)
        self.assertIn("resource Confluent, PVC, dan PV tidak tersisa; namespace dipertahankan untuk Traefik", cte)
        cdep = (ROOT / "jenkins/Jenkinsfile-confluent-dev-deploy").read_text()
        self.assertIn('NAMESPACE harus epslog', cdep)
        self.assertIn("TRAEFIK_NAMESPACE harus sama dengan NAMESPACE", cdep)
        cs = (ROOT / "scripts/create-secrets.sh").read_text()
        self.assertIn('if [ "${TRAEFIK_NAMESPACE}" != "${NAMESPACE}" ]; then', cs)
        self.assertIn("awk '!seen[$0]++'", cs)
        rb = RUNBOOK.read_text()
        self.assertNotIn("namespace `traefik-dev`", rb)
        self.assertNotIn("Target namespace traefik-dev", rb)
        self.assertNotIn("namespace traefik-dev hilang", rb)
        self.assertIn("namespace `epslog`", rb)

    def test_teardown_confluent_tidak_palsu_sukses(self):
        tea = (ROOT / "jenkins/Jenkinsfile-confluent-dev-teardown").read_text()
        self.assertIn("PATH=${PROJECT_DIR}/assets/tools/bin:${PROJECT_DIR}/assets/tools/helm3:${env.PATH}", tea)
        self.assertNotIn("LD_LIBRARY_PATH", tea)
        self.assertIn("set -euo pipefail", tea)
        self.assertIn("command -v \"${T}\"", tea)
        # Delete tidak boleh ditelan || true
        for line in tea.splitlines():
            if "delete " in line and "|| true" in line:
                self.fail(f"delete ditelan: {line.strip()}")
        # Verifikasi namespace tidak boleh menganggap kubectl gagal sebagai hilang
        self.assertIn("NotFound", tea)
        # Cakupan application resources doc co-delete-deployment
        for kind in ("clusterlinks", "confluentrolebindings", "connectors", "kafkatopics",
                     "schemaexporters", "schemas", "kafkarestclasses", "usmagents"):
            self.assertIn(kind, tea, kind)
        # KafkaRestClass tidak boleh dihapus sebelum finalizer rolebinding selesai.
        sec2a = tea[tea.index("Hapus application resources"):tea.index("Hapus komponen Confluent")]
        self.assertNotIn("kafkarestclasses", sec2a)
        self.assertNotIn("delete confluentrolebindings --all", sec2a)
        self.assertIn("grep -v '/internal-'", sec2a)
        pos_wait = tea.index("Wait rolebinding + hapus KafkaRestClass")
        pos_krc = tea.index("delete kafkarestclasses")
        pos_kafka = tea.index("delete kafka --all")
        self.assertLess(pos_wait, pos_krc, "KafkaRestClass dihapus sebelum rolebinding bersih")
        self.assertLess(pos_krc, pos_kafka, "Kafka dihapus sebelum KafkaRestClass")
        self.assertIn("KafkaRestClass TIDAK dihapus", tea)
        self.assertIn("patch manual finalizer", tea)
        self.assertNotIn("controlcenter-tls \\\n", tea)
        self.assertIn('delete pod test-client --ignore-not-found', tea)
        self.assertIn('dev-lock.sh" acquire', tea)
        self.assertIn('dev-lock.sh" release', tea)
        dep_lock = (ROOT / "jenkins/Jenkinsfile-confluent-dev-deploy").read_text()
        self.assertIn('dev-lock.sh" acquire', dep_lock)
        self.assertIn('dev-lock.sh" release', dep_lock)
        # Teardown lain juga wajib PATH tool
        for name in ("Jenkinsfile-traefik-dev-teardown", "Jenkinsfile-confluent-dev-teardown"):
            t = (ROOT / "jenkins" / name).read_text()
            self.assertIn("assets/tools/bin", t, name)

    def test_runbook_job_table(self):
        t = RUNBOOK.read_text()
        for job in ("traefik-dev-deploy", "traefik-dev-teardown",
                    "confluent-dev-deploy", "confluent-dev-teardown",
                    "confluent-dev-functional-testing",
                    "confluent-pre-deployment-checklist",
                    ):
            self.assertIn(job, t, job)
        self.assertIn("TRAEFIK_CONFIRM", t)
        self.assertIn("TRAEFIK_TEARDOWN_CONFIRM", t)
        urut = ["## 0.0 Prasyarat platform", "## 0.1 Sertifikat PKI", "## 0.2 Tool agent Jalur B",
                "## 0.2b Mirror image agent ke Nexus", "## 0.3 Pod template", "## 0.4 Repo GitHub",
                "## 0.5 Credential GitHub dan Nexus uploader",
                "## 0.6 Nilai environment dev lewat GitHub", "## 0.7 Credential dev-secrets-env",
                "## 0.7d Staging artefak ke Nexus", "## 0.7e Job bootstrap confluent-dev-bootstrap",
                "## 0.8 Buat 7 job dev",
                "## 0.9 Verifikasi tujuh job dev", "## 0.10 Job pertama: preflight"]
        pos = [t.find(h) for h in urut]
        self.assertNotIn(-1, pos, [h for h, p2 in zip(urut, pos) if p2 == -1])
        self.assertEqual(pos, sorted(pos), "urutan Section 0 salah")
        self.assertIn("Import repository", t)
        self.assertNotIn("git push", t)
        for key in ("REGISTRY_PASS", "TRAEFIK_DASHBOARD_PASS"):
            self.assertIn(key, t, key)
        for key in ("REGISTRY_LEGACY_PASS", "JENKINS_ADMIN_PASS", "JENKINS_ADMIN_USER"):
            self.assertNotIn(key, t, key)
        self.assertIn("dev-secrets-env", t)
        self.assertNotIn("Rahasia environment dev Confluent", t)
        self.assertIn("memakai placeholder", t)
        self.assertNotIn("grep -c '^export'", t)
        self.assertIn("Secret file", t)
        self.assertIn("2 baris", t)
        self.assertNotIn("empat chart", t)
        self.assertNotIn("Section 4 setelah checklist", t)
        self.assertNotIn("6.1 Confluent harus selesai", t)
        self.assertIn("Ulangi langkah 3 sampai 10", t)
        self.assertIn("Section 3 setelah checklist", t)
        self.assertIn("5.1 Confluent harus selesai", t)
        self.assertNotIn("Nilai divalidasi job pertama di 0.5", t)
        self.assertNotIn("JENKINS_NAMESPACE", t)
        self.assertNotIn("ENVFILE_PATH", t)
        for w in ("Choice Parameter", "`TRAEFIK_CONFIRM`",
                  "Envfile dirakit: 44 variabel",
                  "`CHECK_MODE` | `REPORT`, `STRICT`"):
            self.assertIn(w, t, w)
        self.assertNotIn("GRAFANA_ADMIN_PASS", t)
        self.assertNotIn("MONITORING_TEARDOWN_CONFIRM", t)
        self.assertIn("tool statis, chart, dan aset lain dari `${PROJECT_DIR}/assets`", t)
        for f in (ROOT / "jenkins").glob("Jenkinsfile-*"):
            j = f.read_text()
            self.assertIn("REPO_DIR", j, f.name)
            env_line = [l for l in j.splitlines() if "withEnv([" in l][0]
            self.assertIn('"REPO_DIR=${REPO_DIR}"', env_line, f.name)
            self.assertNotIn('"CERT_DIR=${CERT_DIR}"', env_line, f.name)
            self.assertNotIn("ENVFILE_PATH", j, f.name)
            self.assertNotIn("${PROJECT_DIR}/scripts/", j, f.name)
            self.assertNotIn("${PROJECT_DIR}/certs", j, f.name)
        self.assertFalse((ROOT / "scripts/deploy-monitoring.sh").exists())
        self.assertIn("## 0.9 Verifikasi tujuh job dev", t)
        self.assertIn("## 1.1 Jalankan job APPLY", t)
        # Operator tanpa terminal: 0.1 hanya UI Jenkins, tanpa perintah CLI.
        sec01 = t.split("## 0.1 Sertifikat PKI", 1)[1].split("## 0.2", 1)[0]
        self.assertNotIn("```", sec01)
        for cli in ("create-csr.sh", "verify-pki.sh", "openssl", "ENVFILE=", "kubectl"):
            self.assertNotIn(cli, sec01, cli)
        self.assertIn("Secret file", sec01)
        for cid in ("dev-pki-fullchain", "dev-pki-privkey", "dev-pki-cacerts"):
            self.assertIn(cid, sec01, cid)
        self.assertNotIn("podman build", t)
        self.assertNotIn(". ./.env.permata", t)
        self.assertNotIn('-p "${REGISTRY_PASS}"', t)
        self.assertIn("Hapus `env/dev-secrets.env` setelah upload", t)
        csr = (ROOT / "scripts/create-csr.sh").read_text()
        self.assertIn("env/.env.dev.template", csr)
        self.assertIn("PERINGATAN: env/.env.dev tidak ada", csr)
        self.assertIn("PKI-VERIFY-SELESAI", t)
        self.assertIn("fullchain.pem", t)
        self.assertNotIn("rootca.key", t.split("## 0.1 Sertifikat PKI",1)[1].split("## 0.2",1)[0])
        self.assertFalse((ROOT / "certs/cacerts.pem.20261223-121339.der.bak").exists())
        self.assertFalse((ROOT / "certs/playground-root-ca.pem").exists())
        self.assertNotIn("TLS_MODE", t)
        for f in ("scripts/create-csr.sh","scripts/verify-pki.sh"):
            self.assertTrue((ROOT / f).exists(), f)
        self.assertFalse((ROOT / "scripts/create-certs.sh").exists(), "create-certs harus dihapus")
        cr = (ROOT / "crds/confluent-components.yaml.template").read_text()
        kk = (ROOT / "crds/kafka-kraft.yaml.template").read_text()
        # CFK 3.3 tidak mendukung TLS client Prometheus/Alertmanager (CRD tanpa
        # mountedVolumes; operator tidak memasang volume dependensi TLS).
        for c in ("prometheus-client-tls","alertmanager-client-tls"):
            self.assertNotIn(c, cr, c)
        self.assertNotIn("prometheus-client-tls", kk)
        self.assertNotIn("mountedVolumes", cr)
        self.assertNotIn("mountedVolumes", kk)
        self.assertIn("url: http://controlcenter", kk)
        self.assertIn("`create-secrets.sh` membuat Secret TLS dengan prefix `-tls` untuk enam komponen", t)
        self.assertNotIn("salinan `traefik-tls` di `jenkins`", t)
        vp = (ROOT / "scripts/verify-pki.sh").read_text()
        self.assertIn("env/.env.dev tidak ada, memakai env/.env.dev.template", vp)
        for w in ("traefik-only", "ca\\.crt"):
            self.assertIn(w, vp, w)
        env = (ROOT / "env/.env.dev.template").read_text()
        self.assertNotIn("TLS_MODE", env)
        self.assertIn("PRE-FLIGHT OK", t)
        self.assertIn("stage('Checkout')", (ROOT / "jenkins/Jenkinsfile-traefik-dev-deploy").read_text())
        self.assertIn("checkout scm", (ROOT / "jenkins/Jenkinsfile-traefik-dev-deploy").read_text())
        self.assertIn("credential `dev-secrets-env`", t)
        self.assertIn("cflt-agent", t)
        for w in ("Tokens (classic)", "Token name", "Generate token",
                  "Username with password",
                  "Select a type of credential", "Next", "Scope", "Description", "Create",
                  "github-cfk-jenkins-read", "nexus-uploader",
                  "https://github.com/risangadlih/cfk-jenkins",
                  "raw-hosted/tools/<name>", "helm-hosted/<name>.tgz",
                  "raw-hosted/connectors/<zip>", "confluent-dev-bootstrap", "v3.19.5",
                  "21 rolebinding terkelola"):
            self.assertIn(w, t, w)
        self.assertNotIn("MONITORING_CONFIRM", t)
        self.assertNotIn("GRAFANA_ADMIN_PASS", t)
        self.assertNotIn("Fine-grained tokens", t)
        self.assertIn("managing-your-personal-access-tokens", t)
        self.assertIn("plugins.jenkins.io/credentials", t)
        self.assertIn("editing-files", t)
        self.assertIn("semua pod READY dan Running", t)
        self.assertIn("tanpa perintah terminal", t)
        self.assertNotIn("CONFIG_FILE", t)
        self.assertNotIn("curl -sk -u \"admin:", t)
        self.assertIn("New Item", t.split("# Section 1")[0])
        self.assertNotIn("New Item", t.split("# Section 1")[1])
        self.assertFalse((ROOT / "scripts/sync-pipeline-repo.sh").exists())
        self.assertIn("FUNCTIONAL_CONFIRM", t)
        self.assertNotIn("MONITORING_TEARDOWN_CONFIRM", t)
        self.assertNotIn("confluentrolebinding", (ROOT / "tests/functional-test.sh").read_text())
        self.assertIn("get confluentrolebinding", (ROOT / "tests/run-functional-test.sh").read_text())
        self.assertNotIn("confluent-permata.svc", (ROOT / "tests/functional-test.sh").read_text())
        self.assertNotRegex(t, r"(?m)^\s*ssh\s")
        self.assertIn("Langkah:", t)
        self.assertNotIn("helm uninstall", t)
        self.assertNotIn("```", t)

    def test_github_nexus_dev_seed_dan_placeholder(self):
        t = RUNBOOK.read_text()
        for lst in ("`jenkins/`", "`scripts/`", "`crds/`", "`values/`", "`env/.env.dev.template`",
                    "`assets/*.sha256`", "`assets/images.txt`",
                    "`assets/plugins/SHA256SUMS-connectors.txt`", "`.gitignore`",
                    "`env/dev-secrets.env`", "`certs/`", "`assets/tools/`",
                    "`assets/charts/*.tgz`", "`assets/plugins/*.zip`", "`work/`"):
            self.assertIn(lst, t, lst)
        self.assertIn("Generate token", t)
        self.assertIn("github-cfk-jenkins-read", t)
        self.assertIn("nexus-uploader", t)
        seed = (ROOT / "scripts/seed-nexus-pvc.sh").read_text()
        for w in ("raw-hosted", "helm-hosted", "repository/raw-hosted/",
                  "check_repos", "GAGAL SEED: artefak", "DRY-RUN", "APPLY", "TEARDOWN",
                  "TEARDOWN-OK", "DRY-RUN-OK"):
            self.assertIn(w, seed, w)
        self.assertNotIn("confluentinc-kafka-connect", seed)
        self.assertNotIn("assets/plugins", seed)
        for bad in ("raw.directory", "raw.asset1", "helm.asset", "nexus://",
                    "dpkg-deb", "ar x", "https://dl.k8s.io", "https://github.com/jqlang",
                    "https://deb.debian.org", "https://get.helm.sh"):
            self.assertNotIn(bad, seed, bad)
        self.assertIn("https://lb-svr.playground.id:8443/#browse/upload", t)
        for bad in ("--creds", "--dest-creds", "-p \"${REGISTRY_PASS}",
                    "-p \"${NEXUS", "-u \"${NEXUS", "-u \"${REGISTRY"):
            self.assertNotIn(bad, seed, bad)
        js = (ROOT / "jenkins/Jenkinsfile-confluent-dev-bootstrap").read_text()
        self.assertIn("nexus-uploader", js)
        self.assertIn("usernamePassword(credentialsId:", js)
        self.assertIn("SEED-VERIFY-OK", js)
        self.assertIn("verify-pvc-tools.sh", js)
        self.assertNotIn("string(credentialsId:", js)
        for w in ("BOOTSTRAP_MODE", "DRY-RUN", "APPLY", "TEARDOWN", "BOOTSTRAP_MODE=\"TEARDOWN\""):
            self.assertIn(w, js, w)
        self.assertNotIn("SHA256SUMS-connectors", js)
        chk = (ROOT / "scripts/pre-deployment-checklist.sh").read_text()
        self.assertIn('S8-plugins-local WARN SKIP', chk)
        self.assertIn('S8-plugins-sum WARN WARN', chk)
        self.assertIn('S8-plugins-anon WARN WARN', chk)
        self.assertNotIn('S8-plugins-local CRITICAL', chk)
        vfy = (ROOT / "scripts/verify-pvc-tools.sh").read_text()
        self.assertIn("printf '${X}' | X=ok", vfy)
        self.assertNotIn("envsubst\" --version", vfy)
        self.assertNotIn("version: 41.7.1", (ROOT / "jenkins/Jenkinsfile-traefik-dev-deploy").read_text())
        seed_genv = (ROOT / "scripts/render-dev-env.sh").read_text()
        self.assertIn("GAGAL: envfile memuat placeholder", seed_genv)
        self.assertIn("seed-nexus-pvc.sh", (ROOT / "scripts/README.md").read_text())
        self.assertFalse((ROOT / "scripts/sync-pipeline-repo.sh").exists())
        charts = (ROOT / "assets/charts.sha256").read_text()
        for c in ("traefik-41.7.1.tgz", "confluent-for-kubernetes-0.1718.99.tgz"):
            self.assertIn(c, charts, c)
        for c in ("prometheus-31.0.2.tgz", "grafana-10.5.15.tgz"):
            self.assertNotIn(c, charts, c)
        self.assertIn("73f2015c8527caa649e902c0c8c2acca702b21aaad9161b23ea4dc1d24ce3a66",
                      (ROOT / "assets/tools/helm3/SHA256SUM").read_text())
        self.assertIn("v3.19.5", (ROOT / "docs/DEPENDENCIES.md").read_text())
        self.assertNotIn("3.22" ".1", (ROOT / "docs/DEPENDENCIES.md").read_text())
        self.assertNotIn("cflt-tools", (ROOT / "docs/DEPENDENCIES.md").read_text())
        self.assertNotIn("cflt-tools", (ROOT / "assets/images.txt").read_text())

    def test_dependency_table(self):
        doc = (ROOT / "docs/DEPENDENCIES.md").read_text()
        rows = re.findall(r"\| `([^`]+)` \|[^|]+\| (ya|tidak) \|", doc)
        self.assertTrue(rows, "tabel dependency kosong")
        for path, wajib in rows:
            if wajib == "ya":
                self.assertTrue((ROOT / path).exists(), f"{path} wajib ada")
        for gone in ("assets/manifests/local-path-storage.yaml",
                     "assets/manifests/calico-v3.33.0.yaml",
                     "assets/tools/helm-v4.3.0-linux-amd64.tar.gz",
                     "assets/charts/jenkins-5.9.66.tgz",
                     "assets/charts/cert-manager-v1.21.2.tgz"):
            self.assertFalse((ROOT / gone).exists(), gone)
        self.assertIn("inbound-agent", doc)

    def test_values_dev_dihapus(self):
        self.assertFalse((ROOT / "values/dev").exists(), "values/dev tidak boleh ada")
        self.assertFalse((ROOT / "values/permata-config.env").exists())

    def test_jenkinsfile_braces_seimbang(self):
        for f in (ROOT / "jenkins").glob("Jenkinsfile-*"):
            t = f.read_text()
            self.assertEqual(t.count("{"), t.count("}"), f"{f.name} kurung tidak seimbang")

    def test_urutan_pipeline_dukung_prasyarat(self):
        self.assertFalse((ROOT / "jenkins/Jenkinsfile-confluent-dev-monitoring-deploy").exists())
        self.assertFalse((ROOT / "jenkins/Jenkinsfile-confluent-dev-monitoring-teardown").exists())
        dep = (ROOT / "jenkins/Jenkinsfile-confluent-dev-deploy").read_text()
        self.assertNotIn("GAGAL PRERFLT: ${CERT_DIR}", dep)
        self.assertNotIn("tidak ada plugin zip di ${PROJECT_DIR}/assets/plugins", dep)
        self.assertIn("CERTS-DEPLOY-OK", dep)
        pre = dep.split("stage('Pre-flight')", 1)[1].split("stage('Namespace')", 1)[0]
        self.assertNotIn("rootca.crt", pre)
        self.assertIn("stage('Namespace')", dep)
        self.assertIn("NAMESPACE-OK", dep)
        self.assertLess(dep.find("stage('Namespace')"), dep.find("stage('Secrets pull + certs')"))
        t = RUNBOOK.read_text()
        self.assertIn("wildcard diambil dari credential `dev-pki-fullchain`", t)

    def test_agent_image_konsisten_dev(self):
        for f in list((ROOT / "assets").rglob("*.md")) + list((ROOT / "jenkins").glob("Jenkinsfile-*")) + [RUNBOOK]:
            t = f.read_text()
            self.assertNotIn("cflt-tools-2", t, f.name)
        img = (ROOT / "assets/images.txt").read_text()
        self.assertIn("inbound-agent:3398.v6017b_7079644-1-jdk21", img)
        readme = (ROOT / "assets/images/jenkins-agent/README.md").read_text()
        self.assertIn("inbound-agent", readme)
        self.assertIn("helm3/helm", readme)
        self.assertNotIn("cflt-tools", readme)
        t = RUNBOOK.read_text()
        self.assertIn("cflt-agent", t)
        self.assertNotIn("JENKINS_NAMESPACE", t)
        self.assertIn("tidak disimpan di git", (ROOT / "docs/DEPENDENCIES.md").read_text())

    def test_deploy_urutan_pki_assets_traefik(self):
        d = (ROOT / "jenkins/Jenkinsfile-confluent-dev-deploy").read_text()
        lines = d.splitlines()
        # Assets sebelum Pre-flight (PVC kosong tidak gagal cek chart)
        i_stage = lambda name: next(i for i,l in enumerate(lines) if f"stage('{name}')" in l)
        self.assertLess(i_stage('Assets'), i_stage('Pre-flight'))
        # verify-pki setelah create-secrets.sh penuh, bukan setelah PULL_SECRETS_ONLY
        i_verify = next(i for i,l in enumerate(lines) if 'scripts/verify-pki.sh' in l)
        full = [i for i,l in enumerate(lines) if 'bash "${REPO_DIR}/scripts/create-secrets.sh"' in l and 'PULL_SECRETS_ONLY' not in l]
        self.assertTrue(full, "create-secrets penuh tidak ada")
        self.assertGreater(i_verify, full[0])
        pull = [i for i,l in enumerate(lines) if 'PULL_SECRETS_ONLY=1' in l]
        self.assertTrue(pull)
        self.assertFalse(any(pull[0] < i < i_verify and 'verify-pki.sh' in lines[i] for i in range(len(lines))))
        # cek Traefik di Pre-flight, tidak ada stage Traefik-guard terpisah
        self.assertIn("deployment traefik tidak ada", d)
        self.assertNotIn("stage('Traefik-guard')", d)
        # runbook 49 variabel
        self.assertIn("Envfile dirakit: 44 variabel", RUNBOOK.read_text())

    def test_jenkinsfile_env_template_dan_secret_file(self):
        helper = (ROOT / "scripts/render-dev-env.sh").read_text()
        self.assertIn("env/.env.dev.template", helper)
        self.assertIn('cat "${DEV_SECRETS}"', helper)
        self.assertIn("GAGAL: envfile memuat placeholder", helper)
        self.assertIn("Envfile dirakit:", helper)
        for f in (ROOT / "jenkins").glob("Jenkinsfile-*"):
            t = f.read_text()
            self.assertIn("render-dev-env.sh", t, f.name)
            self.assertIn("file(credentialsId:", t, f.name)
            self.assertNotIn("string(credentialsId:", t, f.name)
            self.assertNotIn("CONFIG_FILE", t, f.name)
            self.assertNotIn("permata-config.env", t, f.name)
        dep = (ROOT / "jenkins/Jenkinsfile-traefik-dev-deploy").read_text()
        self.assertIn("PRE-FLIGHT OK", dep)
        self.assertIn("kubectl auth can-i ${C}", dep)
        self.assertIn("tool ${T} tidak ada di image agent", dep)
        self.assertNotIn("K8S_" + "MATRIX", dep)
        self.assertIn("K8S-OK", dep)
        self.assertIn("1.28", dep)
        self.assertIn("1.36", dep)
        self.assertNotIn('= "v1.31.4"', dep)
        checklist = (ROOT / "scripts/pre-deployment-checklist.sh").read_text()
        self.assertIn('3.3.*) K8S_RANGE="1.28 1.36"', checklist)
        cj = (ROOT / "jenkins/Jenkinsfile-confluent-pre-deployment-checklist").read_text()
        self.assertIn("pre-deployment-checklist.sh", cj)
        self.assertNotIn("v1.31.4", cj)
        helper = (ROOT / "scripts/render-dev-env.sh").read_text()
        self.assertIn("NSEC", helper)
        self.assertIn('"${NSEC}" -eq 2 ]', helper)
        for f in (ROOT / "jenkins").glob("Jenkinsfile-*"):
            self.assertIn("render-dev-env.sh", f.read_text(), f.name)
        deploy = (ROOT / "jenkins/Jenkinsfile-confluent-dev-deploy").read_text()
        self.assertIn("Gate CR ready", deploy)
        # S0-S8 milik job checklist; job deploy hanya deploy CFK.
        self.assertNotIn("Pre-deployment checklist", deploy)
        self.assertNotIn("pre-deployment-checklist.sh", deploy)
        self.assertIn("pre-deployment-checklist.sh", (ROOT / "jenkins/Jenkinsfile-confluent-pre-deployment-checklist").read_text())
        self.assertNotIn("stage('C3 gate')", deploy)
        self.assertNotIn("stage('Functional test')", deploy)
        self.assertNotIn("run-functional-test.sh", deploy)
        rb = (ROOT / "jenkins/Jenkinsfile-confluent-dev-rbac").read_text()
        self.assertIn("RBAC_CONFIRM", rb)
        self.assertIn("apply-rolebindings.sh", rb)
        self.assertNotIn("apply-rolebindings.sh", deploy)
        self.assertIn("confluent-dev-rbac", RUNBOOK.read_text())
        self.assertIn("CR-READY-OK", deploy)
        self.assertIn("pod belum READY", deploy)
        self.assertIn("pod belum Running", deploy)
        func = (ROOT / "jenkins/Jenkinsfile-confluent-dev-functional-testing").read_text()
        self.assertIn("STATUS-RESOURCE-OK", func)
        tea = (ROOT / "jenkins/Jenkinsfile-traefik-dev-teardown").read_text()
        self.assertIn("DEV-BERSIH", tea)
        self.assertIn("PV-DEV-BERSIH", tea)

    def test_functional_dry_run_dan_rbac_delete(self):
        func = (ROOT / "jenkins/Jenkinsfile-confluent-dev-functional-testing").read_text()
        self.assertIn("def CONFIRM = env.FUNCTIONAL_CONFIRM ?: 'DRY-RUN'", func)
        self.assertIn("CONFIRM in ['DRY-RUN', 'RUN', 'DELETE']", func)
        self.assertIn('"FUNCTIONAL_CONFIRM=${CONFIRM}"', func)
        self.assertIn("Pre-flight DRY-RUN OK", func)
        self.assertIn("MODE ${CONFIRM}: functional suite dilewati", func)
        self.assertIn("CONFIRM == 'DELETE'", func)
        self.assertIn("CONFIRM != 'DELETE'", func)
        self.assertIn("Pre-flight DELETE OK", func)
        self.assertIn("scripts/delete-functional-artifacts.sh", func)
        self.assertIn("delete-functional-test.sh", (ROOT / "scripts/delete-functional-artifacts.sh").read_text())
        self.assertIn("DROP STREAM IF EXISTS FTEST_ORDERS DELETE TOPIC", (ROOT / "tests/delete-functional-test.sh").read_text())
        self.assertIn("for ATTEMPT in 1 2 3 4", (ROOT / "tests/delete-functional-test.sh").read_text())
        self.assertIn("ftest-datagen", (ROOT / "tests/delete-functional-test.sh").read_text())
        dt = (ROOT / "tests/delete-functional-test.sh").read_text()
        self.assertIn("ftest-value?permanent=true", dt)
        self.assertIn('DELETE "${SR}/subjects/ftest-value"', dt)
        self.assertIn("ftest-value/versions", dt)
        self.assertIn("if (CONFIRM == 'RUN')", func)
        self.assertIn("if [ \"${FUNCTIONAL_CONFIRM}\" = \"RUN\" ]", func)
        # Manifest dari template tracked, bukan crds/test-client.yaml yang gitignored.
        self.assertIn("crds/test-client.yaml.template", func)
        self.assertNotIn('"${REPO_DIR}/crds/test-client.yaml"', func)
        rb = (ROOT / "jenkins/Jenkinsfile-confluent-dev-rbac").read_text()
        self.assertIn("CONFIRM in ['DRY-RUN', 'APPLY', 'DELETE']", rb)
        self.assertIn("delete-rolebindings-managed.sh", rb)
        self.assertNotIn("delete-rolebindings-ftest.sh", rb)
        self.assertNotIn("-ftest-", rb)
        self.assertIn('[ "${RBAC_CONFIRM}" = "DELETE" ]', rb)
        managed = (ROOT / "scripts/delete-rolebindings-managed.sh").read_text()
        self.assertIn("rbac-rolebindings.yaml.template", managed)
        self.assertIn("-ftest- masih ada", managed)
        self.assertNotIn("grep -v '^internal-'", managed)
        self.assertIn("RBAC DELETE OK", managed)
        apply = (ROOT / "scripts/apply-rolebindings.sh").read_text()
        self.assertLess(apply.index("--dry-run=server"), apply.index("delete confluentrolebinding"))
        # Binding ftest dipisah ke job functional testing.
        ftest = (ROOT / "crds/rbac-ftest-rolebindings.yaml.template").read_text()
        for n in ("sr-ftest-devwrite-subject", "sr-ftest-devread-subject", "sr-ftest-resourceowner-subject",
                  "connect-ftest-resourceowner", "connect-ftest-devmanage",
                  "connect-ftest-devwrite", "connect-ftest-devread",
                  "ksql-ftest-devmanage", "ksql-ftest-devwrite", "ksql-ftest-devread"):
            self.assertIn(n, ftest)
        rb_tpl = (ROOT / "crds/rbac-rolebindings.yaml.template").read_text()
        self.assertNotIn("-ftest-", rb_tpl)
        self.assertNotIn("c3-system-admin", rb_tpl)
        self.assertEqual(rb_tpl.count("kind: ConfluentRolebinding"), 21)
        for name, scope in (("sr-system-admin", "schemaRegistryClusterId"),
                            ("connect-system-admin", "connectClusterId"),
                            ("ksql-system-admin", "ksqlClusterId")):
            block = next(b for b in rb_tpl.split("---") if f"  name: {name}" in b)
            self.assertIn("role: SystemAdmin", block)
            self.assertIn(scope, block)
        for tpl in (rb_tpl, ftest):
            self.assertIn("${RBAC_PRINCIPAL}", tpl)
            self.assertNotRegex(tpl, r"name: svc-cflt-")
            self.assertNotIn("name: cflt_adm", tpl)
        self.assertIn("RBAC_PRINCIPAL", (ROOT / "scripts/generate-crds.sh").read_text())
        self.assertIn("export RBAC_PRINCIPAL=cflt_adm", (ROOT / "env/.env.dev.template").read_text())
        self.assertIn("TRAEFIK_DASHBOARD_PASS", (ROOT / "scripts/create-secrets.sh").read_text())
        self.assertNotIn("PLATFORM_ADMINS", func)
        self.assertIn('RBAC_PRINCIPAL:-cflt_adm', func)
        rb_txt = RUNBOOK.read_text()
        self.assertIn("principal layanan LDAP", rb_txt)
        self.assertIn("bukan Kubernetes ServiceAccount", rb_txt)
        self.assertNotIn("tidak memakai akun manusia `cflt_adm`", rb_txt)
        self.assertIn("cflt-admins", rb_txt)
        self.assertIn("apply-ftest-rolebindings.sh", func)
        self.assertIn("rbac-ftest-rolebindings.yaml", func)
        self.assertIn("delete-rolebindings-ftest.sh", (ROOT / "scripts/delete-functional-artifacts.sh").read_text())
        script = (ROOT / "scripts/delete-rolebindings-ftest.sh").read_text()
        self.assertIn("FUNCTIONAL RBAC DELETE OK", script)
        rb_runbook = RUNBOOK.read_text()
        self.assertIn("`DRY-RUN`, `APPLY`, `DELETE`", rb_runbook)
        self.assertIn("`DRY-RUN`, `RUN`, `DELETE`", rb_runbook)
        self.assertIn("FUNCTIONAL DELETE OK", rb_runbook)
        self.assertIn("RBAC FTEST OK", rb_runbook)
        self.assertIn("RBAC DELETE OK", rb_runbook)
        self.assertIn("Pre-flight DRY-RUN OK", rb_runbook)
        self.assertIn("for _ in $(seq 1 30)", func)
        self.assertIn("items_succeeded=", func)

    def test_template_sesuai_definisi(self):
        # Definisi template: kerangka dengan variabel, tanpa komentar, tanpa nilai lab.
        for f in list((ROOT / "crds").glob("*.template")) + [
                ROOT / "values/traefik-values.yaml",
                ]:
            t = f.read_text()
            for line in t.splitlines():
                self.assertFalse(line.strip().startswith("#"), f"{f.name}: {line}")
            self.assertNotIn("confluent-permata", t, f.name)
        tml = (ROOT / "env/.env.dev.template").read_text()
        self.assertIn("# Confluent Platform environment template (dev).", tml)
        self.assertNotIn("Satu sumber nilai environment dev", tml)
        for bad in ("OFFLINE", "POD_CIDR", "LOCAL_PATH_VERSION", "NEXUS_HOST",
                    "NEXUS_PORT", "NEXUS_REGISTRY", "LDAP_SVC_BASE",
                    "JENKINS_URL", "JENKINS_NODE", "CP_VERSION", "CFK_VERSION",
                    "CFK_CHART_VERSION", "C3_VERSION", "TRAEFIK_CHART_VERSION",
                    "JENKINS_CHART_VERSION", "PLATFORM_ADMINS", "Bank Permata"):
            self.assertNotIn(bad, tml, bad)
        # create-secrets tetap punya semua kunci yang ia butuh.
        cs = (ROOT / "scripts/create-secrets.sh").read_text()
        for key in ("LOCAL_PATH_NAMESPACE", "CERT_MANAGER_NAMESPACE",
                    "fullchain.pem", "cacerts.pem", "privkey.pem", "ca.crt"):
            self.assertIn(key, cs, key)
        for key in ("KAFKA_USER", "MDS_ADMIN_USER", "SR_CLIENT_USER",
                    "CONNECT_CLIENT_USER", "KSQL_CLIENT_USER", "C3_CLIENT_USER"):
            self.assertNotIn(key, tml, key)
            self.assertNotIn(key, cs, key)

    def test_runbook_tanpa_ssh_dan_tanpa_env_lab(self):
        t = RUNBOOK.read_text()
        self.assertNotRegex(t, r"(?m)^\s*ssh\s")
        self.assertNotIn(".env.permata.example", t)
        self.assertNotIn("runbook-confluent-v2", t)
        self.assertIn("Secret file", t)
        self.assertIn("pencil", t)
        # kubectl dan cd hanya di Section 1 (lab) dan alternatif lab di 8.2
        parts = t.split("\n# Section ")
        for part in parts[1:]:
            nama = part.splitlines()[0]
            if nama.startswith(("1 ",)) or "hanya untuk lab" in part:
                continue
            for line in part.splitlines():
                self.assertFalse(line.strip().startswith("kubectl "),
                                 f"kubectl di {nama}: {line}")
        for old in ("traefik-deploy-dev", "traefik-teardown-dev", "infra-permata-deploy",
                    "confluent-permata-deploy-dev", "confluent-permata-teardown-dev",
                    "confluent-permata-akses-testing-dev",
                    "confluent-pre-deployment-checklist-dev",
                    "confluent-permata-monitoring-dev"):
            self.assertNotIn(old, t, old)

    def test_gitignore_tanpa_aturan_lab(self):
        g = (ROOT / ".gitignore").read_text()
        self.assertNotIn("!.env.permata.example", g)
        self.assertNotIn("env/.env.permata", g)
        self.assertNotIn(".confluent.env", g)
        self.assertIn("env/.env.dev", g)
        self.assertIn(".env.dev", g)
        self.assertNotIn(".env.permata", g)
        self.assertIn("!crds/*.yaml.template", g)

    def test_tanpa_fallback_env_permata(self):
        aktif = list((ROOT / "scripts").glob("*.sh")) + list((ROOT / "tests").glob("*.sh"))
        aktif += list((ROOT / "jenkins").glob("Jenkinsfile*")) + [RUNBOOK]
        for f in aktif:
            self.assertNotIn(".env.permata", f.read_text(), f.relative_to(ROOT))
        helper = (ROOT / "scripts/render-dev-env.sh").read_text()
        self.assertIn("ENVFILE:-${REPO_DIR}/env/.env.dev", helper)
        for f in ("scripts/apply-rolebindings.sh", "scripts/delete-rolebindings-managed.sh",
                  "scripts/apply-ftest-rolebindings.sh", "scripts/delete-rolebindings-ftest.sh",
                  "scripts/delete-functional-artifacts.sh", "scripts/verify-registry-images.sh",
                  "tests/run-functional-test.sh"):
            self.assertIn("${PROJECT_DIR}/env/.env.dev", (ROOT / f).read_text(), f)
        self.assertIn("${PROJECT_DIR}/env/.env.dev",
                      (ROOT / "scripts/pre-deployment-checklist.sh").read_text())


    def test_test_client_tanpa_kunci_server(self):
        tpl = (ROOT / "crds/test-client.yaml.template").read_text()
        self.assertIn("automountServiceAccountToken: false", tpl)
        self.assertIn("key: cacerts.pem", tpl)
        self.assertNotIn("fullchain.pem", tpl)
        self.assertNotIn("privkey.pem", tpl)
        for f in ("tests/functional-test.sh", "tests/delete-functional-test.sh"):
            t = (ROOT / f).read_text()
            self.assertNotIn("--cert /certs", t, f)
            self.assertNotIn("--key /certs", t, f)
            self.assertIn("--cacert /certs/cacerts.pem", t, f)

    def test_functional_gagal_tidak_hijau_palsu(self):
        run = (ROOT / "tests/run-functional-test.sh").read_text()
        self.assertIn('ringkasan suite tidak ditemukan', run)
        self.assertIn('[ "${SUITE_RC}" -eq 0 ]', run)
        self.assertIn('[ "${PASS}" -gt 0 ]', run)
        self.assertIn("exec -i", run)
        self.assertNotIn("exec test-client -- env", run)
        self.assertIn('RB_PRINCIPAL="${RBAC_PRINCIPAL:-cflt_adm}"', run)
        self.assertIn("${B} ${STATE:-TIDAK ADA}", run)
        self.assertIn("10 rolebinding ftest CREATED", run)
        for n in ("sr-ftest-devwrite-subject", "connect-ftest-resourceowner", "ksql-ftest-devread"):
            self.assertIn(n, run)
        dt = (ROOT / "tests/delete-functional-test.sh").read_text()
        self.assertIn("list_valid()", dt)
        self.assertIn('list_valid "$RS" && ! has_name', dt)
        self.assertIn('list_valid "$RT" && ! has_name', dt)
        self.assertNotIn('echo "$LIST" | grep -q \'"ftest-value"\' && bad', dt)

    def test_secret_tidak_lewat_argumen_exec(self):
        func = (ROOT / "jenkins/Jenkinsfile-confluent-dev-functional-testing").read_text()
        self.assertIn("exec -i test-client", func)
        self.assertNotIn('U="${C3_CLIENT_USER}" P="${C3_CLIENT_PASS}"', func)
        self.assertNotIn('T="${TOK}" C="${C3}"', func)
        dfa = (ROOT / "scripts/delete-functional-artifacts.sh").read_text()
        self.assertIn("exec -i test-client", dfa)
        self.assertNotIn('exec test-client -- env', dfa)


    def test_kunci_lintas_job_dan_tools_terverifikasi(self):
        for f in ("jenkins/Jenkinsfile-confluent-dev-functional-testing",
                  "jenkins/Jenkinsfile-confluent-dev-rbac"):
            t = (ROOT / f).read_text()
            self.assertIn('dev-lock.sh" acquire', t, f)
            self.assertIn('dev-lock.sh" release', t, f)
        lock = (ROOT / "scripts/dev-lock.sh").read_text()
        self.assertIn("create configmap", lock)
        self.assertIn("LOCK-STALE", lock)
        man = (ROOT / "assets/tools.sha256").read_text()
        for gone in ("unzip", "libjq.so.1", "libonig.so.5"):
            self.assertNotIn(gone, man)
        for f in (ROOT / "jenkins").glob("Jenkinsfile-*"):
            self.assertNotIn("LD_LIBRARY_PATH", f.read_text(), f.name)
        self.assertNotIn("unzip", (ROOT / "scripts/pre-deployment-checklist.sh").read_text())
        verify = (ROOT / "scripts/verify-pvc-tools.sh").read_text()
        for gone in ("unzip", "LIB=", "LD_LIBRARY_PATH", "libjq", "libonig"):
            self.assertNotIn(gone, verify, gone)
        self.assertFalse((ROOT / "assets/images/jenkins-agent/Dockerfile").exists())
        self.assertFalse((ROOT / "assets/images/jenkins-agent/agent-build").exists())
        self.assertFalse((ROOT / "work/agent-build").exists())
        rb = RUNBOOK.read_text()
        sec02 = rb.split("## 0.2 Tool agent Jalur B", 1)[1].split("## 0.3 Pod template", 1)[0]
        self.assertNotIn("```", sec02)
        for cli in ("curl ", "skopeo", "kubectl ", "agent-build", "Dockerfile", "unzip", "libjq", "libonig"):
            self.assertNotIn(cli, sec02, cli)
        func = (ROOT / "jenkins/Jenkinsfile-confluent-dev-functional-testing").read_text()
        self.assertIn("verify-pvc-tools.sh", func)
        self.assertNotIn("fetch_tool", func)
        self.assertNotIn("/repository/raw-hosted/tools/", func)
        self.assertIn('port-forward pod/controlcenter-0 :9090', func)
        self.assertNotIn("19090:9090", func)


    def test_delete_idempoten_dan_http_403_jelas(self):
        func = (ROOT / "jenkins/Jenkinsfile-confluent-dev-functional-testing").read_text()
        self.assertEqual(func.count("scripts/apply-ftest-rolebindings.sh"), 1)
        self.assertNotIn("MODE DELETE: rolebinding ftest dipasang sementara", func)
        for b in ("sr-suite-subject-owner", "connect-suite-connector-owner",
                  "connect-suite-topic-manage", "connect-suite-group-read",
                  "ksql-suite-topic-manage", "ksql-suite-group-read"):
            self.assertIn(b, func)
        self.assertIn("jalankan confluent-dev-rbac mode APPLY dulu", func)
        self.assertIn("MODE DELETE: binding cleanup RBAC siap", func)
        dt = (ROOT / "tests/delete-functional-test.sh").read_text()
        self.assertIn("tidak berizin (HTTP 403)", dt)
        self.assertIn("tidak bisa diverifikasi: tidak berizin", dt)


if __name__ == "__main__":
    unittest.main()
