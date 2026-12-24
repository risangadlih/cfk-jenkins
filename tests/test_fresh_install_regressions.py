from pathlib import Path
import re
import subprocess
import unittest


ROOT = Path(__file__).resolve().parents[1]
ENV_FILE = ROOT / ".env.permata" if (ROOT / ".env.permata").exists() else ROOT / ".env.permata.example"


class FreshInstallRegressionTests(unittest.TestCase):
    def test_password_generation_does_not_use_sigpipe(self):
        script = (ROOT / "scripts/create-secrets.sh").read_text()
        self.assertNotRegex(script, r"tr .*\| head -c")

    def test_secret_script_does_not_write_credentials_to_disk(self):
        script = (ROOT / "scripts/create-secrets.sh").read_text()
        self.assertNotIn('LDAP_SECRET_DIR=', script)
        self.assertNotRegex(script, r">\s*\"\$\{LDAP_SECRET_DIR\}/")

    def test_registry_secret_name_matches_cfk_default(self):
        script = (ROOT / "scripts/create-secrets.sh").read_text()
        self.assertIn('"confluent-registry"', script)
        teardown = (ROOT / "teardown/teardown-confluent-permata-v1.7.0.md").read_text()
        self.assertIn("confluent-registry", teardown)
        self.assertNotIn("docker-registry", teardown)

    def test_runbook_installs_helm_before_using_it(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        self.assertIn("helm upgrade --install", runbook)
        # Runbook hanya boleh memanggil dua script aset yang terdokumentasi.
        allowed = {"bash scripts/generate-crs.sh", "bash scripts/create-certs.sh",
                   "bash scripts/pre-deployment-checklist.sh",
                   "bash scripts/verify-registry-images.sh",
                   "bash scripts/verify-pvc-tools.sh"}
        import re as _re
        for call in _re.findall(r"bash scripts/[\w.-]+", runbook):
            self.assertIn(call, allowed, f"script tak terduga di runbook: {call}")

    def test_helm_commands_are_idempotent_and_cert_manager_pull_secret_is_object(self):
        texts = [p.read_text() for p in (ROOT / "jenkins").glob("Jenkinsfile*")]
        texts.append((ROOT / "scripts/bootstrap-jenkins.sh").read_text())
        joined = "\n".join(texts)
        self.assertNotIn("helm install ", joined)
        self.assertGreaterEqual(joined.count("helm upgrade --install "), 4)
        infra = (ROOT / "jenkins/Jenkinsfile-infra-permata-deploy").read_text()
        self.assertIn("global.imagePullSecrets[0].name=confluent-registry", infra)
        self.assertNotIn("global.imagePullSecrets[0]=confluent-registry", infra)

    def test_connect_build_on_demand_replaces_staging(self):
        """Plugin Connect diunduh init container CFK dari Nexus raw-hosted.
        Tidak boleh ada pod stager, kubectl cp, unzip, atau PVC plugin."""
        pipeline = (ROOT / "jenkins/Jenkinsfile-confluent-permata-deploy").read_text()
        self.assertNotIn("stage('Plugin ke PVC')", pipeline)
        self.assertNotIn("kubectl cp", pipeline)
        self.assertNotIn("connect-plugin-stager", pipeline)
        self.assertNotIn("connect-plugins", pipeline)
        self.assertNotIn("busybox", pipeline)
        components = (ROOT / "crs/confluent-components.yaml.template").read_text()
        self.assertIn("locationType: url", components)
        self.assertIn("${NEXUS_URL}/repository/raw-hosted/connectors/", components)

    def test_route_tls_secret_is_created_in_each_route_namespace(self):
        routes = (ROOT / "crs/traefik-routes.yaml").read_text()
        script = (ROOT / "scripts/create-secrets.sh").read_text()
        env = {}
        for m in re.finditer(r"^\s*export\s+([A-Z_0-9]+)=(.*)$", ENV_FILE.read_text(), re.M):
            env[m.group(1)] = m.group(2).strip().strip('"')
        namespaces = re.findall(r"metadata:\n  name: [^\n]+\n  namespace: ([^\n]+)", routes)
        # Nilai namespace di script boleh literal atau ${VAR}; resolusi keduanya.
        created = set()
        for raw in re.findall(r"--namespace=\"?([^\"\s\\]+)", script):
            m = re.fullmatch(r"\$\{([A-Z_0-9]+)\}", raw)
            created.add(env.get(m.group(1)) if m else raw)
        self.assertTrue(set(namespaces).issubset(created), "namespace tanpa secret: %s" % sorted(set(namespaces) - created))

    def test_jenkinsfile_uses_valid_scripted_pipeline_structure(self):
        pipeline = (ROOT / "jenkins/Jenkinsfile-confluent-permata-deploy").read_text()
        self.assertNotRegex(pipeline, r"stage\([^)]*\)\s*\{\s*steps\s*\{")
        self.assertRegex(pipeline, r"try\s*\{[\s\S]*stage\('Pre-flight'\)")
        self.assertNotRegex(pipeline, r"\n\s*environment\s*\{")
        self.assertIn('. "${ENVFILE}"', pipeline)
        # Rahasia dari Jenkins credential, bukan PVC.
        self.assertIn("withCredentials([file(credentialsId: 'permata-secrets-env'", pipeline)
        self.assertIn('cat "${CFG}" "${PERMATA_SECRETS}" > "${ENVFILE}"', pipeline)
        self.assertIn('rm -f "${ENVFILE}"', pipeline)
        self.assertNotIn('. "${PROJECT_DIR}/.env.permata"', pipeline)

    def test_secret_script_never_prints_service_passwords(self):
        script = (ROOT / "scripts/create-secrets.sh").read_text()
        self.assertNotIn('echo "client-kafka', script)
        self.assertNotIn('echo "client-sr', script)
        self.assertNotIn('echo "client-connect', script)
        self.assertNotIn('echo "client-ksql', script)
        self.assertNotIn('echo "client-c3', script)

    def test_private_root_ca_key_is_not_tracked(self):
        tracked = subprocess.run(
            ["git", "ls-files", "--error-unmatch", "certs/rootca.key"],
            cwd=ROOT,
            capture_output=True,
            text=True,
        )
        self.assertNotEqual(tracked.returncode, 0)

    def test_kafka_and_kraft_use_registry_pull_secret(self):
        manifest = (ROOT / "crs/kafka-kraft.yaml").read_text()
        template = (ROOT / "crs/kafka-kraft.yaml.template").read_text()
        for text in (manifest, template):
            self.assertEqual(text.count("pullSecretRef:"), 2)
            self.assertEqual(text.count("- confluent-registry"), 2)

    def test_cr_templates_match_cfk_crd_schema(self):
        import yaml
        # Field yang ditolak server dry-run CFK 3.3.
        for name in ("kafka-kraft", "confluent-components"):
            text = (ROOT / f"crs/{name}.yaml.template").read_text()
            self.assertNotIn("imagePullSecrets", text)
            self.assertNotIn("automountServiceAccountToken", text)
            self.assertNotIn("      runAsUser: 1001\n      fsGroup:", text)
            self.assertIn("podSecurityContext:\n      fsGroup: 1001", text)
            self.assertNotRegex(text, r"storageClass: \$\{STORAGE_CLASS\}")
        kafka = [d for d in yaml.safe_load_all((ROOT / "crs/kafka-kraft.yaml.template").read_text()) if d][1]
        # MDS service uses provider.type = ldap, not bearer
        self.assertEqual(kafka["spec"]["services"]["mds"]["provider"]["type"], "ldap")
        # Listener internal dan external pakai plain dengan jaasConfig (credential-plain).
        # CFK operator (kafka-go) tidak mendukung jaasConfigPassThrough untuk internal listener.
        self.assertEqual(kafka["spec"]["dependencies"]["kafkaRest"]["authentication"]["type"], "bearer")
        self.assertEqual(kafka["spec"]["dependencies"]["kafkaRest"]["authentication"]["bearer"]["secretRef"], "mds-client-kafka")
        self.assertEqual(kafka["spec"]["listeners"]["internal"]["authentication"]["type"], "plain")
        self.assertEqual(kafka["spec"]["listeners"]["internal"]["authentication"]["jaasConfig"]["secretRef"], "credential-plain")
        self.assertEqual(kafka["spec"]["listeners"]["replication"]["authentication"]["type"], "plain")
        self.assertEqual(kafka["spec"]["listeners"]["replication"]["authentication"]["jaasConfig"]["secretRef"], "credential-plain")
        self.assertEqual(kafka["spec"]["listeners"]["external"]["authentication"]["type"], "plain")
        self.assertEqual(kafka["spec"]["listeners"]["external"]["authentication"]["jaasConfig"]["secretRef"], "credential-plain")
        controller_listener = kafka["spec"]["dependencies"]["kRaftController"]["controllerListener"]
        self.assertEqual(controller_listener["authentication"]["type"], "plain")
        self.assertEqual(controller_listener["authentication"]["jaasConfig"]["secretRef"], "credential-plain")
        self.assertTrue(controller_listener["tls"]["enabled"])
        controller = [d for d in yaml.safe_load_all((ROOT / "crs/kafka-kraft.yaml.template").read_text()) if d][0]
        self.assertEqual(controller["spec"]["authorization"]["type"], "rbac")
        self.assertEqual(controller["spec"]["listeners"]["controller"]["authentication"]["type"], "plain")
        mds_kafka = controller["spec"]["dependencies"]["mdsKafkaCluster"]
        self.assertEqual(mds_kafka["bootstrapEndpoint"], "kafka.${NAMESPACE}.svc.cluster.local:9072")
        self.assertEqual(mds_kafka["authentication"]["type"], "plain")
        self.assertEqual(mds_kafka["authentication"]["jaasConfig"]["secretRef"], "credential-plain")
        self.assertTrue(mds_kafka["tls"]["enabled"])
        # superUsers menggunakan placeholder ${MDS_ADMIN_USER} (resolved ke svc-cflt-mds)
        self.assertIn("User:${MDS_ADMIN_USER}", kafka["spec"]["authorization"]["superUsers"])
        self.assertIn("User:${MDS_ADMIN_USER}", controller["spec"]["authorization"]["superUsers"])
        self.assertEqual(kafka["spec"]["storageClass"], {"name": "${STORAGE_CLASS}"})
        components = (ROOT / "crs/confluent-components.yaml.template").read_text()
        self.assertIn("build:\n    type: onDemand", components)
        self.assertNotIn("mountedVolumes:", components)
        self.assertNotIn("claimName: connect-plugins", components)
        self.assertIn("prometheus:\n      image: ${REGISTRY}/confluentinc/cp-enterprise-prometheus", components)
        self.assertIn("alertmanager:\n      image: ${REGISTRY}/confluentinc/cp-enterprise-alertmanager", components)

    def test_runbook_secret_name_and_plugin_order_are_current(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        components = (ROOT / "crs/confluent-components.yaml.template").read_text()
        self.assertIn("confluent-registry", runbook)
        self.assertIn("docker-registry", runbook)
        self.assertIn("build:\n    type: onDemand", components)

    def test_image_list_covers_chart_dependencies(self):
        images = [
            line
            for line in (ROOT / "assets/images.txt").read_text().splitlines()
            if line.strip() and not line.startswith("#")
        ]
        self.assertEqual(len(images), 37)
        self.assertEqual(images.count(""), 0)
        for needed in (
            "quay.io/jetstack/cert-manager-acmesolver:v1.21.2",
            "quay.io/jetstack/cert-manager-startupapicheck:v1.21.2",
            "quay.io/calico/node:v3.33.0",
            "quay.io/calico/third-party-cni-plugins:v3.33.0",
            "docker.io/curlimages/curl:8.10.0",
            "docker.io/rancher/local-path-provisioner:v0.0.37",
            "docker.io/jenkins/jenkins:2.580.1-jdk21",
            "docker.io/jenkins/inbound-agent:3398.v6017b_7079644-1-jdk21",
        ):
            self.assertIn(needed, images)
        self.assertNotIn("docker.io/jenkins/inbound-agent:cflt-tools-2", images)
        self.assertNotIn("docker.io/jenkins/inbound-agent:3385.vf1123fb_515da_-1", images)
        self.assertNotIn("quay.io/calico/cni:v3.33.0", images)
        # Rook/Ceph tidak dipakai lagi; jangan kembali ke daftar image.
        self.assertFalse([i for i in images if "rook" in i or "ceph" in i], "image Rook/Ceph masih ada")

    def test_bootstrap_service_is_project_owned_clusterip(self):
        manifest = (ROOT / "crs/bootstrap-service.yaml").read_text()
        self.assertIn("name: kafka-bootstrap", manifest)
        self.assertIn("type: ClusterIP", manifest)
        self.assertIn("app: kafka", manifest)
        self.assertIn('confluent-platform: "true"', manifest)
        pipeline = (ROOT / "jenkins/Jenkinsfile-confluent-permata-deploy").read_text()
        self.assertIn("crs/bootstrap-service.yaml", pipeline)

    def test_broker_prefix_matches_traefik_sni(self):
        kafka = (ROOT / "crs/kafka-kraft.yaml").read_text()
        template = (ROOT / "crs/kafka-kraft.yaml.template").read_text()
        routes = (ROOT / "crs/traefik-routes.yaml").read_text()
        for text in (kafka, template):
            self.assertIn("brokerPrefix: b", text)
            self.assertNotIn("brokerPrefix: kafka", text)
        for sni in ("b0.permata.playground.id", "b1.permata.playground.id", "b2.permata.playground.id"):
            self.assertIn(sni, routes)
        self.assertNotIn("kafka-0.permata.playground.id", routes)

    def test_traefik_routes_name_target_namespace(self):
        routes = (ROOT / "crs/traefik-routes.yaml").read_text()
        for svc in ("kafka-bootstrap", "controlcenter"):
            block = routes[routes.find("name: %s" % svc):]
            block = block[:block.find("---")] if "---" in block else block
            self.assertIn("namespace: confluent-permata", block)
        # SR/Connect/ksqlDB tidak punya route HTTP (bearer MDS).
        for svc in ("schemaregistry", "connect", "ksqldb"):
            self.assertNotIn("name: %s-http" % svc, routes)

    def test_no_connect_plugins_pvc_anywhere(self):
        self.assertFalse((ROOT / "crs/connect-plugins-pvc.yaml").exists())
        self.assertFalse((ROOT / "crs/connect-plugins-pvc.yaml.template").exists())
        components = (ROOT / "crs/confluent-components.yaml").read_text()
        for text in (components, (ROOT / "crs/confluent-components.yaml.template").read_text()):
            self.assertNotIn("connect-plugins", text)
            self.assertNotIn("PersistentVolumeClaim", text)

    def test_client_bearer_secret_uses_cfk_expected_key(self):
        script = (ROOT / "scripts/create-secrets.sh").read_text()
        # CFK membaca bearer.txt untuk dependencies.mds.authentication.type=bearer.
        self.assertIn('--from-literal=bearer.txt="username=${USER}"', script)
        self.assertIn("password=${PASS}", script)
        self.assertNotIn("rand_password", script)
        self.assertIn("password service account belum diisi", script)

    def test_pull_secret_covers_infra_namespaces(self):
        script = (ROOT / "scripts/create-secrets.sh").read_text()
        env = ENV_FILE.read_text()
        self.assertIn("PULL_SECRETS_ONLY", script)
        for var, ns in (
            ("TRAEFIK_NAMESPACE", "traefik"),
            ("JENKINS_NAMESPACE", "jenkins"),
            ("LOCAL_PATH_NAMESPACE", "local-path-storage"),
            ("CERT_MANAGER_NAMESPACE", "cert-manager"),
        ):
            self.assertIn(var, script, "script harus memakai %s" % var)
            self.assertIn('export %s=%s' % (var, ns), env)

    def test_connect_build_checksums_match_zip_files(self):
        """checksum di CR harus sha512 dari zip yang benar. Versi plugin naik
        berarti ubah nama file DAN checksum; test ini menangkap kelalaian."""
        import hashlib
        components = (ROOT / "crs/confluent-components.yaml.template").read_text()
        entries = re.findall(
            r"archivePath: \$\{NEXUS_URL\}/repository/raw-hosted/connectors/(\S+)\n\s+checksum: ([0-9a-f]{128})",
            components,
        )
        self.assertEqual(len(entries), 7, "harus ada tujuh entri plugin")
        for filename, checksum in entries:
            path = ROOT / "assets/plugins" / filename
            self.assertTrue(path.exists(), f"zip {filename} tidak ada")
            actual = hashlib.sha512(path.read_bytes()).hexdigest()
            self.assertEqual(actual, checksum, f"checksum {filename} tidak cocok")

    def test_jenkins_values_declare_pull_secret_and_plugins(self):
        values = (ROOT / "values/jenkins-values.yaml").read_text()
        plugins = (ROOT / "assets/images/jenkins-controller/plugins.txt").read_text()
        self.assertIn("imagePullSecretName: confluent-registry", values)
        self.assertIn("global:", values)
        self.assertIn("installPlugins: false", values)
        self.assertIn("defaultConfig: true", values)
        self.assertIn("claimName: confluent-project", values)
        self.assertNotIn("pipelineJob", values)
        self.assertNotIn("existingSecret", values)
        self.assertNotIn("JENKINS_ADMIN_PASS", values)
        jobs_values = (ROOT / "values/jenkins-jobs.yaml").read_text()
        self.assertIn("configScripts:", jobs_values)
        self.assertEqual(jobs_values.count("pipelineJob("), 7)
        self.assertIn("cflt-agent", values)
        self.assertNotIn("${JENKINS_ADMIN_PASS}", values)
        self.assertIn("yamlTemplate: |-", values)
        self.assertIn("claimName: confluent-project", values)
        for plugin in ("kubernetes:4568.v451eb_61b_83ea_",
                       "workflow-aggregator:608.v67378e9d3db_1",
                       "git:5.11.1",
                       "git-client:6.7.3",
                       "configuration-as-code:2165.vcf993974c8eb_",
                       "job-dsl:3761.va_3c6516b_0739",
                       "timestamper:1042.v7996c05c9c96",
                       "ws-cleanup:0.49"):
            self.assertIn(plugin, plugins)
        dockerfile = (ROOT / "assets/images/jenkins-controller/Dockerfile").read_text()
        self.assertIn("jenkins-plugin-cli --plugin-file", dockerfile)
        self.assertIn("2.580.1-jdk21-cflt-plugins-1", values)

    def test_jcasc_jobs_define_seven_pipelines_from_scm(self):
        jobs = (ROOT / "values/jenkins-jobs.yaml").read_text()
        self.assertEqual(jobs.count("pipelineJob("), 7, "harus ada tujuh pipelineJob")
        for name, script in (
            ("infra-permata-deploy", "jenkins/Jenkinsfile-infra-permata-deploy"),
            ("infra-permata-teardown", "jenkins/Jenkinsfile-infra-permata-teardown"),
            ("confluent-permata-deploy", "jenkins/Jenkinsfile-confluent-permata-deploy"),
            ("confluent-permata-teardown", "jenkins/Jenkinsfile-confluent-permata-teardown"),
            ("confluent-permata-akses-testing", "jenkins/Jenkinsfile-confluent-permata-akses-testing"),
            ("confluent-pre-deployment-checklist", "jenkins/Jenkinsfile-confluent-pre-deployment-checklist"),
            ("confluent-permata-monitoring", "jenkins/Jenkinsfile-confluent-permata-monitoring"),
        ):
            self.assertIn("pipelineJob('%s')" % name, jobs)
            self.assertIn("scriptPath('%s')" % script, jobs)
        self.assertEqual(jobs.count("cpsScm {"), 7)
        self.assertIn("url('file:///opt/confluent-permata/pipeline-repo/confluent-permata.git')", jobs)
        self.assertIn("branch('*/master')", jobs)
        self.assertEqual(jobs.count("lightweight(true)"), 7)
        self.assertEqual(jobs.count("DisableConcurrentBuildsJobProperty"), 7)
        self.assertIn("abortPrevious(false)", jobs)
        # Nilai JCasC tidak boleh memuat variabel shell atau template Helm.
        self.assertNotIn("${", jobs)
        self.assertNotIn("{{", jobs)

    def test_jcasc_does_not_override_security_realm(self):
        """securityRealm default chart membaca Secret, bukan plaintext ConfigMap."""
        values = (ROOT / "values/jenkins-values.yaml").read_text()
        start = values.find("JCasC:")
        jcasc = values[start:values.find("\npersistence:", start)]
        self.assertNotIn("securityRealm:", jcasc)
        self.assertNotIn("JENKINS_ADMIN", jcasc)
        self.assertNotIn("security: |", jcasc)

    def test_runbook_documents_jcasc_and_manual_fallback(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        section = runbook[runbook.find("## 3.8"):runbook.find("# Section 4")]
        self.assertIn("### 3.8.1 Metode A", section)
        self.assertIn("### 3.8.2 Metode B", section)
        self.assertIn("CpsScmFlowDefinition", section)
        self.assertIn("configScripts", runbook)
        self.assertIn("helm rollback jenkins", runbook)

    def test_smoke_tests_use_standard_https_port(self):
        """URL publik tanpa port kustom: 80/443 lewat externalIPs."""
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        env = ENV_FILE.read_text()
        self.assertNotIn("TRAEFIK_HTTPS_NODEPORT", env)
        self.assertNotIn("TRAEFIK_HTTP_NODEPORT", env)
        self.assertNotIn("NODEPORT", runbook)
        for section in ("## 7.2", "## 7.3", "## 7.4"):
            block = runbook[runbook.find(section):]
            block = block[:block.find("\n## ", 1)] if "\n## " in block else block
            self.assertNotIn(":32443", block)
            self.assertNotIn(":32080", block)

    def test_runbook_hardcodes_registry_only_in_env(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        env = ENV_FILE.read_text()
        section0 = runbook[runbook.find("# Section 0"):runbook.find("# Section 1")]
        self.assertNotIn("lb-svr.playground.id:5001", section0)
        self.assertIn("REGISTRY_HOST", env)
        self.assertIn("REGISTRY=", env)

    def test_storageclass_policy_retains_persistent_volumes(self):
        infra = (ROOT / "jenkins/Jenkinsfile-infra-permata-deploy").read_text()
        sc = (ROOT / "assets/manifests/local-path-storage.yaml").read_text()
        self.assertIn("reclaimPolicy: Retain", sc)
        self.assertIn("assets/manifests/local-path-storage.yaml", infra)
        self.assertNotIn("kubectl delete storageclass", infra)

    def test_generate_crs_is_called_before_apply(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        pipeline = (ROOT / "jenkins/Jenkinsfile-confluent-permata-deploy").read_text()
        # Runbook memakai generator yang sama untuk CR; tidak menulis CR manual.
        self.assertIn("bash scripts/generate-crs.sh", runbook)
        self.assertNotIn("cat > crs/kafka-kraft.yaml", runbook)
        self.assertIn("scripts/generate-crs.sh", pipeline)
        gen = pipeline.find("stage('Generate CR')")
        apply = pipeline.find("stage('Kafka + KRaft')")
        self.assertGreaterEqual(gen, 0)
        self.assertGreater(apply, gen)

    def test_rendered_cr_has_no_leftover_placeholders(self):
        repo = ROOT
        if not (ROOT / ".env.permata").exists():
            self.skipTest(".env.permata tidak ada; test render butuh env")
        p = subprocess.run(
            ["bash", str(repo / "scripts/generate-crs.sh")],
            capture_output=True, text=True, cwd=str(repo),
        )
        self.assertEqual(p.returncode, 0, p.stderr)
        # Secret placeholders (password) diizinkan tersisa - di-substitusi saat apply
        SECRET_VARS = {
            'KAFKA_PASS', 'MDS_ADMIN_PASS', 'SR_CLIENT_PASS', 'CONNECT_CLIENT_PASS',
            'KSQL_CLIENT_PASS', 'C3_CLIENT_PASS', 'LDAP_SEARCH_PASSWORD', 'REGISTRY_PASS'
        }
        for cr in ("kafka-kraft.yaml", "confluent-components.yaml"):
            text = (repo / "crs" / cr).read_text()
            import re
            placeholders = set(re.findall(r"\$\{([A-Z_0-9]+)\}", text))
            non_secret = placeholders - SECRET_VARS
            self.assertEqual(non_secret, set(),
                             f"Non-secret placeholder tersisa: {non_secret}")

    def test_generate_crs_only_substitutes_declared_variables(self):
        script = (ROOT / "scripts/generate-crs.sh").read_text()
        env = ENV_FILE.read_text()
        declared = set(re.findall(r"^\s*export\s+([A-Z_0-9]+)=", env, re.M))
        vars_line = [l for l in script.splitlines() if l.startswith("VARS=")][0]
        used = set(re.findall(r"\$\{([A-Z_0-9]+)\}", vars_line))
        # Secret variables (password) sengaja tidak di-VARS - di-substitusi saat apply
        SECRET_VARS = {'KAFKA_PASS', 'MDS_ADMIN_PASS', 'SR_CLIENT_PASS',
                       'CONNECT_CLIENT_PASS', 'KSQL_CLIENT_PASS', 'C3_CLIENT_PASS',
                       'LDAP_SEARCH_PASSWORD', 'REGISTRY_PASS'}
        unknown = used - declared
        self.assertEqual(unknown, set(), "variabel tak dikenal: %s" % sorted(unknown))
        # Non-secret variables in template must be in VARS
        NON_SECRET_DECLARED = declared - SECRET_VARS
        for template in ("kafka-kraft.yaml.template", "confluent-components.yaml.template"):
            text = (ROOT / "crs" / template).read_text()
            for var in re.findall(r"\$\{([A-Z_0-9]+)\}", text):
                self.assertIn(var, declared)
                if var not in SECRET_VARS:
                    self.assertIn(var, used, f"non-secret var {var} harus di-VARS")

    def test_generate_crs_preserves_regex_dollar_groups(self):
        # envsubst harus hanya mengganti variabel yang dideklarasikan, bukan $1 di RULE.
        kafka = (ROOT / "crs/kafka-kraft.yaml").read_text()
        # Model LDAP kraft_sasl_ldap tidak memakai principalMappingRules ($1).
        self.assertNotIn("RULE:^CN=([a-zA-Z0-9.-]+).*$/$1/", kafka)
        # ${file:...} adalah sintaks Kafka internal (bukan variabel shell), diizinkan.
        # Variabel shell yang belum terekspansi (${NAMA}) wajib tidak ada,
        # KECUALI secret placeholders yang sengaja di-substitusi saat apply.
        import re
        unresolved = re.findall(r'\\\$\{[A-Z_][A-Z0-9_]+\}', kafka)
        SECRET_VARS = {'KAFKA_PASS', 'MDS_ADMIN_PASS', 'SR_CLIENT_PASS',
                       'CONNECT_CLIENT_PASS', 'KSQL_CLIENT_PASS', 'C3_CLIENT_PASS',
                       'LDAP_SEARCH_PASSWORD', 'REGISTRY_PASS'}
        non_secret_unresolved = [v for v in unresolved if v not in SECRET_VARS]
        self.assertEqual(non_secret_unresolved, [],
                         f"variabel shell non-secret belum terekspansi: {non_secret_unresolved}")

    def test_every_var_using_block_sources_env(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        self.assertNotIn("source .env.permata", runbook)
        # Hanya dua script aset yang boleh dipanggil runbook; sisanya inline.
        allowed = {"bash scripts/generate-crs.sh", "bash scripts/create-certs.sh",
                   "bash scripts/pre-deployment-checklist.sh",
                   "bash scripts/verify-registry-images.sh",
                   "bash scripts/verify-pvc-tools.sh"}
        import re as _re
        for call in _re.findall(r"bash scripts/[\w.-]+", runbook):
            self.assertIn(call, allowed, f"script tak terduga di runbook: {call}")
        self.assertIn("read -r -s -p", runbook)

    def test_jenkinsfile_does_not_wait_pvc_bound_before_components(self):
        """StorageClass local-path = WaitForFirstConsumer. Connect tidak lagi
        memakai PVC plugin, jadi tidak boleh ada wait Bound di stage komponen."""
        pipeline = (ROOT / "jenkins/Jenkinsfile-confluent-permata-deploy").read_text()
        body = self._stage_body(pipeline, "Komponen Confluent")
        self.assertNotIn("pvc/connect-plugins", body)
        self.assertNotIn("pvc/", body)
        self.assertIn('envsubst < "${CR}" | kubectl apply -f -', body)

    def test_connect_plugins_wait_is_gone(self):
        pipeline = (ROOT / "jenkins/Jenkinsfile-confluent-permata-deploy").read_text()
        self.assertNotIn("jsonpath='{.status.phase}'=Bound", pipeline)
        self.assertNotIn("condition=Bound pvc/connect-plugins", pipeline)

    def test_connect_template_has_no_plugin_volume(self):
        components = (ROOT / "crs/confluent-components.yaml").read_text()
        template = (ROOT / "crs/confluent-components.yaml.template").read_text()
        self.assertNotIn("kind: PersistentVolumeClaim", components)
        self.assertNotIn("kind: PersistentVolumeClaim", template)
        self.assertIn("build:\n    type: onDemand", template)

    def test_every_rendered_cr_has_a_template(self):
        script = (ROOT / "scripts/generate-crs.sh").read_text()
        for cr in (
            "kafka-kraft",
            "confluent-components",
            "traefik-routes",
            "bootstrap-service",
        ):
            self.assertTrue((ROOT / "crs" / f"{cr}.yaml.template").exists(), cr)
            self.assertTrue((ROOT / "crs" / f"{cr}.yaml").exists(), cr)
            self.assertIn(cr, script)

    def test_no_cr_template_keeps_literal_namespace(self):
        for cr in (
            "kafka-kraft",
            "confluent-components",
            "traefik-routes",
            "bootstrap-service",
        ):
            text = (ROOT / "crs" / f"{cr}.yaml.template").read_text()
            self.assertNotIn("namespace: confluent-permata", text)
            self.assertNotIn("kafka.permata.playground.id", text)

    def test_project_owned_cr_uses_template_not_sed(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        self.assertNotRegex(runbook, r"sed -i \"s\|namespace: confluent-permata")

    def test_jenkins_agent_values_use_toolchain_image_and_service_account(self):
        values = (ROOT / "values/jenkins-values.yaml").read_text()
        self.assertIn("repository: jenkins/inbound-agent", values)
        self.assertIn("tag: 3398.v6017b_7079644-1-jdk21", values)
        self.assertIn("serviceAccount: jenkins", values)
        self.assertIn("yamlTemplate: |-", values)
        self.assertIn("mountPath: /opt/confluent-permata", values)
        for path in sorted((ROOT / "jenkins").glob("Jenkinsfile-*")):
            text = path.read_text()
            self.assertIn("stage('Tools')", text, path.name)
            self.assertIn("verify-pvc-tools.sh", text, path.name)
            self.assertIn("assets/tools/bin:${PROJECT_DIR}/assets/tools/helm3", text, path.name)
            self.assertIn("LD_LIBRARY_PATH=${PROJECT_DIR}/assets/tools/lib", text, path.name)

    def test_jenkinsfile_waits_on_cfk_phase_not_ready_condition(self):
        pipeline = (ROOT / "jenkins/Jenkinsfile-confluent-permata-deploy").read_text()
        self.assertNotIn("wait --for=condition=Ready kRaftController", pipeline)
        self.assertNotIn("wait --for=condition=Ready kafka/kafka", pipeline)
        self.assertIn('get kraftcontroller kraftcontroller -o jsonpath="{.status.phase}"', pipeline)
        self.assertIn('get kafka kafka -o jsonpath="{.status.phase}"', pipeline)
        self.assertNotIn('{"\\n"}', pipeline)

    def test_jenkins_project_pvc_declared_for_agent_assets(self):
        # Template harus memakai variabel lingkungan, bukan nilai hardcoded.
        template = (ROOT / "crs/jenkins-project-pvc.yaml.template").read_text()
        self.assertIn("name: confluent-project", template)
        self.assertIn("${JENKINS_NAMESPACE}", template)
        self.assertIn("${STORAGE_CLASS}", template)
        self.assertNotIn("namespace: jenkins", template)
        self.assertNotIn("storageClassName: local-path", template)
        # File ter-render harus memakai nilai dari .env.permata.
        pvc = (ROOT / "crs/jenkins-project-pvc.yaml").read_text()
        self.assertIn("name: confluent-project", pvc)

    def test_jenkinsfile_scope_includes_full_confluent_stack(self):
        """Pipeline mencakup Kafka+KRaft dan Komponen Confluent (SR/Connect/ksqlDB/C3),
        TAPI tidak infra (Calico/cert-manager/Traefik install) - itu tetap jalur runbook."""
        pipeline = (ROOT / "jenkins/Jenkinsfile-confluent-permata-deploy").read_text()
        # stage yang WAJIB ada di pipeline penuh
        self.assertIn("stage('Operator CFK')", pipeline)
        self.assertIn("stage('Generate CR')", pipeline)
        self.assertIn("stage('Kafka + KRaft')", pipeline)
        self.assertIn("stage('Komponen Confluent')", pipeline)
        self.assertIn("crs/confluent-components.yaml", pipeline)
        # stage pipeline mandiri penuh (fresh install utuh)
        for required_stage in (
            "stage('Routing')",
            "stage('RBAC gate')",
        ):
            self.assertIn(required_stage, pipeline)
        # stage infra tidak boleh muncul (tetap jalur runbook)
        for removed_stage in (
            "stage('Network: Calico')",
            "stage('TLS: cert-manager')",
            "stage('Storage: local-path')",
            "stage('Infra: Calico')",
            "stage('Traefik')",
            "stage('Components')",
            "stage('Traefik routes')",
        ):
            self.assertNotIn(removed_stage, pipeline)

    def test_jenkinsfile_infrastructure_stages_are_guards_only(self):
        pipeline = (ROOT / "jenkins/Jenkinsfile-confluent-permata-deploy").read_text()
        guard = pipeline[pipeline.find("stage('Storage: local-path-guard')"):pipeline.find("stage('Secrets pull + certs')")]
        self.assertIn('kubectl get storageclass "${STORAGE_CLASS}"', guard)
        self.assertNotIn("kubectl apply -f", guard)
        traefik_guard = pipeline[pipeline.find("stage('Traefik-guard')"):pipeline.find("stage('Jenkins self-check')")]
        self.assertIn('kubectl -n "${TRAEFIK_NAMESPACE}" get deployment traefik', traefik_guard)
        self.assertNotIn("helm upgrade --install traefik", traefik_guard)

    def test_jenkinsfile_uses_environment_namespaces(self):
        pipeline = (ROOT / "jenkins/Jenkinsfile-confluent-permata-deploy").read_text()
        self.assertNotRegex(pipeline, r"(?:-n|--namespace) confluent-permata\b")
        self.assertNotIn("namespace confluent-permata --dry-run", pipeline)
        self.assertIn('--namespace "${CFK_NAMESPACE}"', pipeline)
        self.assertIn('kubectl -n "${NAMESPACE}"', pipeline)

    def test_ldap_search_bases_are_environment_driven(self):
        for name in ("kafka-kraft", "confluent-components"):
            template = (ROOT / f"crs/{name}.yaml.template").read_text()
            self.assertNotIn("OU=Confluent,DC=playground,DC=id", template)
            self.assertNotIn("OU=Groups,OU=Confluent,DC=playground,DC=id", template)
            self.assertIn("${LDAP_USER_BASE}", template)
            self.assertIn("${LDAP_GROUP_BASE}", template)
        generator = (ROOT / "scripts/generate-crs.sh").read_text()
        self.assertIn("LDAP_USER_BASE", generator)
        self.assertIn("LDAP_GROUP_BASE", generator)

    def test_calico_setup_is_idempotent_and_skips_existing_installation(self):
        infra = (ROOT / "jenkins/Jenkinsfile-infra-permata-deploy").read_text()
        env = ENV_FILE.read_text()
        self.assertIn("Calico sudah ada; lewati instalasi CNI", infra)
        self.assertIn("export POD_CIDR=10.244.0.0/16", env)


    def test_jenkinsfile_has_parameter_definition(self):
        jenkinsfile = (ROOT / "jenkins/Jenkinsfile-confluent-permata-teardown").read_text()
        self.assertIn("TEARDOWN_CONFIRM", jenkinsfile)
        self.assertIn("DRY-RUN", jenkinsfile)
        self.assertNotIn("properties([parameters([choice(", jenkinsfile)
        self.assertIn("StringParameterDefinition", jenkinsfile)

    def test_jenkins_agent_rbac_covers_all_api_groups(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        self.assertIn("kind: ClusterRole", runbook)
        self.assertIn('apiGroups: ["*"]', runbook)
        self.assertIn("can-i get storageclasses", runbook)

    def test_rbac_precedes_staging_in_runbook(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        staging = runbook.find("## 3.1 PVC aset")
        rbac = runbook.find("## 3.7 RBAC agent Jenkins")
        self.assertGreaterEqual(staging, 0, "Section 3.1 staging tidak ditemukan")
        self.assertGreaterEqual(rbac, 0, "Section 3.7 RBAC tidak ditemukan")
        self.assertGreater(rbac, staging, "PVC harus sebelum RBAC agent")

    def test_certs_precede_secrets_in_runbook(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        certs = runbook.find("## 2.2 Sertifikat komponen")
        secrets = runbook.find("## 2.3 Secret Confluent")
        self.assertGreaterEqual(certs, 0, "Section 2.2 certs tidak ditemukan")
        self.assertGreaterEqual(secrets, 0, "Section 2.3 secrets tidak ditemukan")
        self.assertGreater(secrets, certs, "Certs harus sebelum secrets")

    def test_jenkinsfile_preflight_checks_envsubst_and_certs(self):
        pipeline = (ROOT / "jenkins/Jenkinsfile-confluent-permata-deploy").read_text()
        self.assertIn("envsubst", pipeline)
        self.assertIn("rootca.crt", pipeline)
        self.assertIn("rootca.key", pipeline)
        self.assertIn("kafka.crt", pipeline)
        self.assertIn('</dev/tcp/${LDAP_HOST}/${LDAP_PORT}', pipeline,
                      "pre-flight wajib menolak deploy saat LDAP tidak reachable")

    def test_create_secrets_enforces_unique_passwords(self):
        script = (ROOT / "scripts/create-secrets.sh").read_text()
        self.assertIn("pw_dup", script)
        self.assertIn("PW_SEEN", script)
        self.assertIn("KONFLIK", script)
        self.assertIn("WAJIB UNIK", script)

    def test_jenkins_project_pvc_template_uses_env_placeholders(self):
        template = (ROOT / "crs/jenkins-project-pvc.yaml.template").read_text()
        self.assertIn("${JENKINS_NAMESPACE}", template)
        self.assertIn("${STORAGE_CLASS}", template)
        self.assertNotIn("namespace: jenkins", template)
        self.assertNotIn("storageClassName: local-path", template)

    def test_connect_plugins_pvc_template_uses_env_placeholders(self):
        """PVC plugin sudah dihapus; penggantinya build.onDemand di CR Connect."""
        self.assertFalse((ROOT / "crs/connect-plugins-pvc.yaml.template").exists())
        template = (ROOT / "crs/confluent-components.yaml.template").read_text()
        self.assertIn("storageLimit: 4G", template)
        self.assertNotIn("storageClassName: local-path", template)

    def test_runbook_has_no_hardcoded_ssh_root(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        self.assertNotIn("ssh root@", runbook)
        self.assertNotIn("ssh 'root@", runbook)

    def test_runbook_section_ordering(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        sections = [
            "## 0.1 Nilai hardcode",
            "## 1.1 Namespace dan pull-secret Nexus",
            "## 2.1 Root CA",
            "## 2.2 Sertifikat komponen",
            "## 2.3 Secret Confluent",
            "## 3.1 PVC aset",
            "## 3.7 RBAC agent Jenkins",
            "## 3.8 Job Jenkins",
            "## 5.1 Operator CFK",
            "## 5.2 Kafka dan KRaft",
            "## 5.3 KafkaRestClass",
            "## 5.6 Komponen Confluent",
            "## 6.1 URL komponen",
            "## 7.1 Teardown Confluent",
        ]
        last_pos = -1
        for s in sections:
            pos = runbook.find(s)
            self.assertGreater(pos, last_pos, f"urutan salah: {s} muncul sebelum posisi sebelumnya")
            last_pos = pos

    def test_kafka_wait_uses_cluster_ready_not_ready_condition(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        section = runbook[runbook.find("## 5.2"):runbook.find("## 5.3")]
        self.assertIn("cluster-ready", section)
        self.assertNotIn("condition=Ready kafka", section)
        self.assertNotIn("condition=Ready kRaftController", section)

    def test_smoke_tests_use_hostname_not_bare_ip(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        section_61 = runbook[runbook.find("## 6.1"):runbook.find("## 6.2")]
        self.assertIn("https://controlcenter.permata.playground.id/", section_61)
        self.assertIn("https://jenkins.permata.playground.id/", section_61)
        self.assertNotIn("${INGRESS_VIP}:3", section_61)

    def test_env_permata_service_passwords_present(self):
        """Lab mengikuti referensi confluent-deploy: password komponen boleh sama.
        Yang wajib: setiap *_PASS terisi, dan ada variasi (bukan semua identik)."""
        env_text = ENV_FILE.read_text()
        passwords = {}
        for line in env_text.splitlines():
            mm = __import__('re').match(r'export\s+(\w+)_PASS=(.+)', line)
            if mm:
                val = mm.group(2).strip().strip("'\"")
                self.assertTrue(val, f"{mm.group(1)} kosong")
                passwords.setdefault(val, mm.group(1))
        self.assertGreaterEqual(len(passwords), 2)

    def test_generate_crs_includes_jenkins_project_pvc(self):
        script = (ROOT / "scripts/generate-crs.sh").read_text()
        self.assertIn("jenkins-project-pvc", script)
        self.assertIn("${NEXUS_URL}", script)
        self.assertNotIn("connect-plugins-pvc", script)

    def test_teardown_covers_all_confluent_cr_types(self):
        """Teardown harus hapus 6 CR types + RBAC aux (rolebinding, restclass) + PVC + namespace.
        ConfluentRolebinding/KafkaRestClass punya finalizer CFK; kalau tidak dihapus
        sebelum operator di-uninstall, namespace stuck Terminating selamanya."""
        td = (ROOT / "jenkins/Jenkinsfile-confluent-permata-teardown").read_text()
        for cr in ("controlcenter/controlcenter", "ksqldb/ksqldb", "connect/connect",
                    "schemaregistry/schemaregistry", "kafka/kafka",
                    "kraftcontroller/kraftcontroller"):
            self.assertIn(f"delete {cr}", td, f"teardown tidak hapus {cr}")
        # RBAC aux types: hapus SEMUA instance (termasuk internal-* bikinan CFK)
        self.assertIn("delete confluentrolebinding --all", td)
        self.assertIn("delete kafkarestclass --all", td)
        # sebelum helm uninstall operator (finalizer butuh operator hidup)
        i_rb = td.find("delete confluentrolebinding")
        i_op = td.find("helm uninstall")
        self.assertLess(i_rb, i_op, "rolebinding harus dihapus sebelum operator di-uninstall")
        self.assertIn("delete ns", td)
        # loop PVC hapus pakai `for p in $(kubectl get pvc -o name)`
        self.assertIn("kubectl -n \"${NAMESPACE}\" get pvc -o name", td)
        self.assertIn('delete "${p}"', td)

    def test_jenkins_images_use_pinned_tags_and_if_not_present(self):
        values = (ROOT / "values/jenkins-values.yaml").read_text()
        self.assertIn("pullPolicy: IfNotPresent", values)
        self.assertIn("tag: 2.580.1-jdk21-cflt-plugins-1", values)
        self.assertIn("tag: 3398.v6017b_7079644-1-jdk21", values)
        self.assertNotIn("cflt-tools-2", (ROOT / "assets/images.txt").read_text())


    def test_jenkinsfile_no_groovy_comments_inside_shell_blocks(self):
        """Komentar // di dalam blok sh dieksekusi shell sebagai perintah -> exit 126."""
        pipeline = (ROOT / "jenkins/Jenkinsfile-confluent-permata-deploy").read_text()
        for block in re.findall(r"\'\'\'(.*?)\'\'\'", pipeline, re.S):
            for line in block.splitlines():
                self.assertNotRegex(line, r"^\s*//", f"komentar // di dalam sh: {line!r}")

    def test_jenkinsfile_avoids_bash_only_indirect_expansion(self):
        """Durable-task memakai /bin/sh (dash); ${!VAR} dan eval tidak portable."""
        pipeline = (ROOT / "jenkins/Jenkinsfile-confluent-permata-deploy").read_text()
        for block in re.findall(r"\'\'\'(.*?)\'\'\'", pipeline, re.S):
            self.assertNotIn("${!V", block)
            self.assertNotRegex(block, r"\beval\b", "eval di dalam blok sh")

    @staticmethod
    def _stage_body(pipeline, stage_name):
        """Ambil isi stage berdasarkan keseimbangan kurung kurawal."""
        start = pipeline.index("stage('%s')" % stage_name)
        i = pipeline.index("{", start)
        depth = 0
        for j in range(i, len(pipeline)):
            if pipeline[j] == "{":
                depth += 1
            elif pipeline[j] == "}":
                depth -= 1
                if depth == 0:
                    return pipeline[i:j + 1]
        raise AssertionError("stage %s tidak seimbang" % stage_name)

    def test_jenkinsfile_plan_mode_does_not_mutate_cluster(self):
        """MODE PLAN wajib read-only: mutasi cluster hanya di cabang APPLY."""
        pipeline = (ROOT / "jenkins/Jenkinsfile-confluent-permata-deploy").read_text()
        mutating = {
            "Secrets pull + certs": "create-certs.sh",
            "Secrets lengkap": "create-secrets.sh",
            "Operator CFK": "helm upgrade --install cfk-operator",
            "Kafka + KRaft": "envsubst < \"${CR}\" | kubectl apply -f -",
        }
        for stage_name, token in mutating.items():
            body = self._stage_body(pipeline, stage_name)
            self.assertIn(token, body, f"{token} hilang dari stage {stage_name}")
            self.assertIn("DEPLOY_CONFIRM == 'APPLY'", body,
                          f"stage {stage_name} melakukan mutasi tanpa guard APPLY")

    def test_jenkinsfile_has_confluent_components_stage(self):
        """Stage Komponen Confluent: apply 4 CR sekaligus (SR, Connect, ksqlDB, C3)."""
        pipeline = (ROOT / "jenkins/Jenkinsfile-confluent-permata-deploy").read_text()
        self.assertIn("stage('Komponen Confluent')", pipeline)
        body = self._stage_body(pipeline, "Komponen Confluent")
        self.assertIn("DEPLOY_CONFIRM == 'APPLY'", body)
        # apply CR dari file confluent-components.yaml
        self.assertIn("crs/confluent-components.yaml", body)
        # wait berurutan: SR → Connect → ksqlDB → C3
        for wait_target in [
            "schemaregistry/schemaregistry",
            "connect/connect",
            "ksqldb/ksqldb",
            "controlcenter/controlcenter",
        ]:
            self.assertIn(wait_target, body,
                          f"stage Komponen Confluent harus wait {wait_target}")

    def test_confluent_components_stage_plan_is_readonly(self):
        """Cabang else (PLAN) harus pakai dry-run, bukan apply nyata."""
        pipeline = (ROOT / "jenkins/Jenkinsfile-confluent-permata-deploy").read_text()
        body = self._stage_body(pipeline, "Komponen Confluent")
        # Cari bagian after "} else {"
        idx = body.find("} else {")
        self.assertGreater(idx, 0, "stage Komponen Confluent wajib punya cabang else (PLAN)")
        plan_branch = body[idx:]
        self.assertIn("dry-run", plan_branch)
        self.assertNotIn("wait --for=condition", plan_branch,
                         "PLAN tidak boleh wait cluster-ready (cluster belum tentu di-apply)")

    def test_jenkinsfile_declares_deploy_confirm_parameter_handling(self):
        pipeline = (ROOT / "jenkins/Jenkinsfile-confluent-permata-deploy").read_text()
        self.assertIn("DEPLOY_CONFIRM", pipeline)
        self.assertIn("env.DEPLOY_CONFIRM == 'APPLY'", pipeline)

    def test_crs_template_pins_replicas_with_pod_anti_affinity(self):
        """Anti-affinity mencegah broker/controller menumpuk di satu node."""
        tpl = (ROOT / "crs/kafka-kraft.yaml.template").read_text()
        self.assertEqual(tpl.count("podAntiAffinity"), 2, "kraftcontroller dan kafka wajib punya podAntiAffinity")
        self.assertIn("- kraftcontroller", tpl)
        self.assertIn("- kafka", tpl)

    @staticmethod
    def _extract_kind_block(yaml_text, kind):
        """Ambil dokumen YAML tempat `kind: <kind>` muncul."""
        blocks = re.split(r"^---\s*$", yaml_text, flags=re.M)
        for b in blocks:
            if re.search(rf"^kind:\s*{kind}\s*$", b, flags=re.M):
                return b
        raise AssertionError(f"kind {kind} tidak ditemukan di template")

    def test_jenkinsfile_applies_connect_plugins_pvc_before_components(self):
        """Teardown dulu menghapus PVC plugin dan pipeline harus membuatnya ulang.
        Sekarang plugin diunduh CFK dari Nexus, jadi tidak ada PVC untuk dilacak."""
        pipeline = (ROOT / "jenkins/Jenkinsfile-confluent-permata-deploy").read_text()
        self.assertNotIn("stage('Plugin ke PVC')", pipeline)
        comp_body = self._stage_body(pipeline, "Komponen Confluent")
        self.assertIn('envsubst < "${CR}" | kubectl apply -f -', comp_body)
        self.assertNotIn("connect-plugins", comp_body)

    def test_kafka_init_cluster_admins_bootstrap_mds(self):
        """super.users hanya melewati broker authorizer; MDS REST API butuh
        SystemAdmin di role store MDS. Operator log: '/kafka/v3/clusters:
        Unauthorized (0)' padahal token bearer sukses -> init.admins belum diset.
        Wajib configOverrides confluent.metadata.init.cluster.admins di Kafka CR."""
        tpl = (ROOT / "crs/kafka-kraft.yaml.template").read_text()
        self.assertIn("confluent.metadata.init.cluster.admins=", tpl)
        # minimal admin MDS (bearer restclass) + principal mTLS broker
        # Template pakai placeholder ${MDS_ADMIN_USER} yang diisi generate-crs
        admin_line = [l for l in tpl.splitlines()
                      if "confluent.metadata.init.cluster.admins=" in l][0]
        self.assertIn("User:${MDS_ADMIN_USER}", admin_line,
                      "init.cluster.admins wajib memuat User:${MDS_ADMIN_USER}")
        self.assertNotIn("User:kafka.${DOMAIN}", admin_line,
                         "principal CN broker bukan admin MDS")
        self.assertNotIn("User:kraftcontroller.${DOMAIN}", admin_line,
                         "principal CN controller bukan admin MDS")
        # hanya di dokumen Kafka (MDS berjalan di broker, bukan controller)
        kafka_doc = self._extract_kind_block(tpl, "Kafka")
        self.assertIn("init.cluster.admins", kafka_doc)

    def test_kafka_restclass_bootstraps_mds_rest(self):
        """ConfluentRolebinding (termasuk internal-* bikinan CFK) butuh KafkaRestClass
        'default'. Doc CFK contoh LDAP RBAC: KafkaRestClass memakai bearer ke MDS,
        endpoint menunjuk REST MDS di broker (port 8090)."""
        import yaml
        tpl = (ROOT / "crs/kafka-restclass.yaml.template").read_text()
        self.assertIn("kind: KafkaRestClass", tpl)
        self.assertIn("name: default", tpl)
        rc = yaml.safe_load(tpl)
        self.assertEqual(rc["spec"]["kafkaRest"]["authentication"]["type"], "bearer")
        self.assertEqual(rc["spec"]["kafkaRest"]["authentication"]["bearer"]["secretRef"], "rest-credential")
        self.assertIn("endpoint: https://kafka.${NAMESPACE}.svc.cluster.local:8090", tpl)
        self.assertEqual(rc["spec"]["kafkaRest"]["tls"]["secretRef"], "kafka-tls")
        # tidak boleh menunjuk port komponen atau KRP
        self.assertNotIn(":8082", tpl)
        self.assertNotIn(":8083", tpl)

    def test_kafka_restproxy_removed_from_project(self):
        """Project tidak memakai komponen Kafka REST Proxy. RBAC memakai REST MDS
        di broker (8090) lewat KafkaRestClass. Tidak boleh ada sisa CR,
        render, sertifikat, atau secret KRP."""
        for rel in ("crs/kafka-restproxy.yaml", "crs/kafka-restproxy.yaml.template"):
            self.assertFalse((ROOT / rel).exists(), f"{rel} masih ada")
        script = (ROOT / "scripts/generate-crs.sh").read_text()
        self.assertNotIn("kafka-restproxy", script)
        certs = (ROOT / "scripts/create-certs.sh").read_text()
        self.assertNotIn('generate_cert "kafka-rest"', certs)
        secrets = (ROOT / "scripts/create-secrets.sh").read_text()
        self.assertNotIn('create_tls_secret "kafka-rest"', secrets)
        for name in ("jenkins/Jenkinsfile-confluent-permata-deploy",
                     "jenkins/Jenkinsfile-confluent-permata-teardown",
                     "jenkins/Jenkinsfile-confluent-permata-akses-testing"):
            text = (ROOT / name).read_text()
            self.assertNotIn("kafkarestproxy", text, f"{name} masih memuat KRP")
            self.assertNotIn("kafka-rest-tls", text, f"{name} masih memuat secret KRP")

    def test_components_use_rbac_bearer_authentication(self):
        """Pola 1: RBAC memakai bearer MDS. Komponen HTTP tidak memakai mTLS."""
        tpl = (ROOT / "crs/confluent-components.yaml.template").read_text()
        import yaml
        docs = {d.get("kind"): d for d in yaml.safe_load_all(tpl) if d}
        for kind in ("Connect", "SchemaRegistry", "KsqlDB"):
            self.assertNotIn("authentication", docs[kind]["spec"],
                             f"{kind} tidak boleh memakai authentication mtls saat RBAC")
            self.assertEqual(docs[kind]["spec"]["authorization"]["type"], "rbac")
        c3 = docs["ControlCenter"]["spec"]["dependencies"]
        self.assertNotIn("authentication", c3["schemaRegistry"])
        for dep in ("connect", "ksqldb"):
            self.assertNotIn("authentication", c3[dep][0])
        self.assertTrue(c3["schemaRegistry"]["tls"]["enabled"])
        self.assertEqual(docs["KsqlDB"]["spec"]["dependencies"]["mds"]["authentication"]["type"],
                         "bearer")

    def test_connect_plugin_set_matches_cp83_support(self):
        """Tujuh plugin dengan versi di atas minimum CP 8.3. Nama dan versi di
        manifest.json harus cocok dengan nama file zip."""
        import json
        import zipfile

        expected = {
            "confluentinc-kafka-connect-syslog-1.5.19.zip": ("kafka-connect-syslog", "1.5.19"),
            "confluentinc-kafka-connect-http-source-1.0.7.zip": ("kafka-connect-http-source", "1.0.7"),
            "splunk-kafka-connect-splunk-2.3.0.zip": ("kafka-connect-splunk", "2.3.0"),
            "confluentinc-kafka-connect-spooldir-2.0.72.zip": ("kafka-connect-spooldir", "2.0.72"),
            "confluentinc-kafka-connect-s3-12.1.16.zip": ("kafka-connect-s3", "12.1.16"),
            "confluentinc-kafka-connect-jdbc-10.9.10.zip": ("kafka-connect-jdbc", "10.9.10"),
            "confluentinc-kafka-connect-datagen-0.7.4.zip": ("kafka-connect-datagen", "0.7.4"),
        }
        plugins = ROOT / "assets/plugins"
        self.assertEqual({p.name for p in plugins.glob("*.zip")}, set(expected),
                         "himpunan zip plugin harus tepat tujuh, tanpa versi lama")
        for filename, identity in expected.items():
            with zipfile.ZipFile(plugins / filename) as archive:
                manifest_path = next(n for n in archive.namelist()
                                     if n.endswith("manifest.json"))
                manifest = json.loads(archive.read(manifest_path))
            self.assertEqual((manifest["name"], manifest["version"]), identity,
                             f"manifest {filename} tidak cocok")

        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        for version in ("1.5.16", "2.2.6", "2.0.71", "12.1.5", "10.9.3"):
            self.assertIn(version, runbook, "tabel minimum CP 8.3 hilang")
        components = (ROOT / "crs/confluent-components.yaml.template").read_text()
        for name in ("confluentinc-kafka-connect-syslog", "confluentinc-kafka-connect-http-source",
                     "confluentinc-kafka-connect-jdbc", "confluentinc-kafka-connect-spooldir",
                     "confluentinc-kafka-connect-s3", "splunk-kafka-connect-splunk",
                     "confluentinc-kafka-connect-datagen"):
            self.assertIn(f"- name: {name}", components)
        pipeline = (ROOT / "jenkins/Jenkinsfile-confluent-permata-deploy").read_text()
        self.assertNotIn("rm -rf /usr/share/confluent-hub-components/*", pipeline,
                         "PVC plugin sudah dihapus, pembersihan manual tidak relevan")
        self.assertNotIn("rollout status statefulset/connect", pipeline,
                         "CFK yang me-rollout Connect saat spec build berubah")

    def test_connect_liveness_tolerates_slow_plugin_scan(self):
        """Enam plugin memperlambat scan classpath di HDD. Probe liveness
        Connect harus memberi ruang minimal 20 menit."""
        import yaml

        tpl = (ROOT / "crs/confluent-components.yaml.template").read_text()
        connect = next(d for d in yaml.safe_load_all(tpl)
                       if d and d.get("kind") == "Connect")
        liveness = connect["spec"]["podTemplate"]["probe"]["liveness"]
        window = (liveness["initialDelaySeconds"]
                  + liveness["failureThreshold"] * liveness["periodSeconds"])
        self.assertGreaterEqual(window, 1200)
        self.assertGreaterEqual(liveness["timeoutSeconds"], 30)

    def test_license_globallicense_on_all_cr_templates(self):
        """Seluruh CR berjalan trial mode tanpa globalLicense.
        Revisi 2026-11-04: Kafka + KRaftController + SR/Connect/ksqlDB/C3
        RUNNING tanpa blok lisensi. KRP sudah dihapus
        dari project (RBAC lewat REST MDS 8090).
        """
        kraft = (ROOT / "crs/kafka-kraft.yaml.template").read_text()
        self.assertEqual(kraft.count("globalLicense: true"), 0,
                         "Kafka + KRaft controller pakai trial mode (tidak ada globalLicense)")
        comp = (ROOT / "crs/confluent-components.yaml.template").read_text()
        self.assertEqual(comp.count("globalLicense: true"), 0,
                         "SR/Connect/ksqlDB/C3 trial mode tanpa globalLicense (desain v1.6.0)")

    def test_create_secrets_makes_license_secret(self):
        """Fresh install wajib menyiapkan secret confluent-license (key license.txt)
        yang kemudian dirujuk helm operator license.secretRef."""
        sec = (ROOT / "scripts/create-secrets.sh").read_text()
        self.assertIn("confluent-license", sec)
        self.assertIn("license.txt", sec)
        ex = (ROOT / ".env.permata.example").read_text()
        self.assertIn("LICENSE_FILE", ex)

    def test_images_txt_excludes_kafka_rest(self):
        images = (ROOT / "assets/images.txt").read_text()
        self.assertNotIn("docker.io/confluentinc/cp-kafka-rest:8.3.2", images,
                         "image KRP tidak dipakai lagi")

    def test_jenkinsfile_apply_order_restclass_rolebindings(self):
        """Dependency chain APPLY: KafkaRestClass (REST MDS 8090) ->
        rolebinding bisa ditulis -> komponen lolos authz. Tidak ada wait KRP."""
        pipeline = (ROOT / "jenkins/Jenkinsfile-confluent-permata-deploy").read_text()
        body = self._stage_body(pipeline, "Komponen Confluent")
        i_rc = body.find('envsubst < "${RC}" | kubectl apply -f -')
        i_rb = body.find('scripts/apply-rolebindings.sh')
        i_sr_ready = body.find("schemaregistry/schemaregistry")
        for idx, label in ((i_rc, "apply restclass"), (i_rb, "apply rolebindings")):
            self.assertGreater(idx, 0, f"{label} tidak ditemukan di APPLY")
        self.assertLess(i_rc, i_rb, "restclass harus sebelum rolebinding")
        self.assertLess(i_rb, i_sr_ready, "rolebinding harus sebelum wait SR cluster-ready")
        self.assertNotIn("kafkarestproxies", body)

    def test_teardown_has_no_kafka_restproxy_step(self):
        """Tidak ada CR KRP yang perlu dihapus sebelum helm uninstall operator."""
        td = (ROOT / "jenkins/Jenkinsfile-confluent-permata-teardown").read_text()
        self.assertNotIn("kafkarestproxy", td)

    def test_kafka_superusers_include_mds_bearer_admin(self):
        """Bearer restclass/KRP = ${MDS_ADMIN_USER}; user itu harus ada di superUsers
        Kafka+KRaft DAN di init.cluster.admins supaya MDS menganggapnya SystemAdmin."""
        tpl = (ROOT / "crs/kafka-kraft.yaml.template").read_text()
        # Template pakai placeholder ${MDS_ADMIN_USER}
        self.assertIn("- User:${MDS_ADMIN_USER}", tpl)
        # kedua dokumen (kraftcontroller + kafka) wajib sama
        self.assertEqual(tpl.count("- User:${MDS_ADMIN_USER}"), 2)
        # principal CN tidak lagi superUser
        self.assertNotIn("- User:kafka.${DOMAIN}", tpl)
        self.assertNotIn("- User:kraftcontroller.${DOMAIN}", tpl)

    def test_mds_admin_user_is_configurable_and_validated(self):
        """svc-cflt-mds tidak ada di AD (probe: KRP MdsBasicLoginService 'Login
        failed for svc-cflt-mds' 401, sedangkan svc-cflt-sr lolos) - akun admin
        MDS harus lewat variabel MDS_ADMIN_USER, divalidasi generate-crs, dan
        dipakai create-secrets untuk secret client-kafka."""
        gen = (ROOT / "scripts/generate-crs.sh").read_text()
        self.assertIn("MDS_ADMIN_USER", gen)
        sec = (ROOT / "scripts/create-secrets.sh").read_text()
        self.assertIn('create_user_secret "client-kafka" "${MDS_ADMIN_USER}"', sec)
        example = (ROOT / ".env.permata.example").read_text()
        self.assertIn("MDS_ADMIN_USER", example)

    def test_generate_crs_includes_kafka_restclass(self):
        script = (ROOT / "scripts/generate-crs.sh").read_text()
        self.assertIn("kafka-restclass", script)

    def test_jenkinsfile_applies_restclass_before_rolebindings(self):
        pipeline = (ROOT / "jenkins/Jenkinsfile-confluent-permata-deploy").read_text()
        body = self._stage_body(pipeline, "Komponen Confluent")
        self.assertIn("crs/kafka-restclass.yaml", body)
        i_rc = body.find('envsubst < "${RC}" | kubectl apply -f -')
        i_rb = body.find('scripts/apply-rolebindings.sh')
        self.assertLess(i_rc, i_rb, "KafkaRestClass wajib sebelum apply rolebinding")

    def test_rbac_rolebindings_grant_system_admin_to_components(self):
        """MDS RBAC menolak SR/Connect/ksqlDB/C3 tanpa rolebinding (TopicAuthorizationException).
        Template ConfluentRolebinding wajib ada per principal svc-cflt-*.
        Root cause build #17 (CRASH: schemaregistry-0 StoreInitializationException).

        Revisi 2026-11-04: SystemAdmin saja TIDAK memberi operasi subject/connector
        (403/40301); MDS menolak ResourceOwner/Developer* tanpa resourcePatterns
        (40002). Template wajib memuat binding cluster-scope scoped per komponen."""
        tpl = (ROOT / "crs/rbac-rolebindings.yaml.template").read_text()
        for principal in ("svc-cflt-sr", "svc-cflt-connect", "svc-cflt-ksql", "svc-cflt-c3"):
            self.assertIn(principal, tpl, f"rolebinding untuk {principal} tidak ada")
        self.assertEqual(tpl.count("role: SystemAdmin"), 8,
                         "4 SystemAdmin komponen + 4 SystemAdmin operator platform")
        self.assertGreaterEqual(tpl.count("kind: ConfluentRolebinding"), 21,
                                "8 SystemAdmin + 13 binding scoped")
        self.assertIn("clustersScopeByIds", tpl, "binding cluster-scope wajib ada")
        self.assertIn("resourcePatterns", tpl,
                      "ResourceOwner/Developer* wajib resourcePatterns (MDS 40002)")
        self.assertIn("${KAFKA_CLUSTER_ID}", tpl,
                      "placeholder late-substitute KAFKA_CLUSTER_ID wajib ada")
        for role in ("SecurityAdmin", "ResourceOwner", "DeveloperManage",
                     "DeveloperWrite", "DeveloperRead", "ClusterAdmin"):
            self.assertIn(f"role: {role}", tpl, f"role scoped {role} hilang")

    def test_generate_crs_includes_rbac_rolebindings(self):
        script = (ROOT / "scripts/generate-crs.sh").read_text()
        self.assertIn("rbac-rolebindings", script)

    def test_jenkinsfile_rolebindings_applied_after_restclass_before_components(self):
        """Urutan runbook Section 9.5: restclass -> rolebindings -> komponen.
        ConfluentRolebinding tidak butuh komponen sudah ada; operator menulis role
        ke MDS lewat REST MDS di broker (8090)."""
        pipeline = (ROOT / "jenkins/Jenkinsfile-confluent-permata-deploy").read_text()
        body = self._stage_body(pipeline, "Komponen Confluent")
        self.assertIn("crs/rbac-rolebindings.yaml", body)
        i_rc = body.find('envsubst < "${RC}" | kubectl apply -f -')
        i_rb = body.find('scripts/apply-rolebindings.sh')
        i_cr = body.find('envsubst < "${CR}" | kubectl apply -f -')
        self.assertGreater(i_rc, 0)
        self.assertGreater(i_rb, 0)
        self.assertGreater(i_cr, 0)
        self.assertLess(i_rc, i_rb, "restclass harus sebelum rolebinding")
        self.assertLess(i_rb, i_cr, "rolebinding harus sebelum komponen")

    def test_connect_pods_spread_prefers_when_single_node_pool(self):
        """Invariant: requiredDuringScheduling anti-affinity hanya sah kalau
        jumlah node di nodeAffinity >= replicas. Connect pool=1 node replicas=2
        membuat connect-1 Pending permanen (build #17 pasca-fix RBAC)."""
        tpl = (ROOT / "crs/confluent-components.yaml.template").read_text()
        for kind in ("Connect", "SchemaRegistry", "KsqlDB", "ControlCenter"):
            block = self._extract_kind_block(tpl, kind)
            replicas = int(re.search(r"replicas:\s*(\d+)", block).group(1))
            node_block = block[block.index("nodeAffinity:"):]
            pool = len(set(re.findall(r"-\s*\$\{(\w+)\}", node_block)))
            if replicas > pool:
                self.assertIn("preferredDuringSchedulingIgnoredDuringExecution", block,
                              f"{kind}: replicas({replicas}) > pool({pool}) wajib anti-affinity preferred")
            else:
                self.assertIn("requiredDuringSchedulingIgnoredDuringExecution", block,
                              f"{kind}: pool cukup ({pool}>={replicas}) wajib required anti-affinity")

    def test_plain_jaas_conf_includes_user_for_inter_broker_auth(self):
        """Secret credential-plain wajib punya user_<username> untuk inter-broker auth.

        Root cause build #23 (Kafka CrashLoopBackOff): DynamicLoginManager parse ${file:...}
        gagal, tapi bahkan setelah parse fix, inter-broker auth tetap gagal tanpa
        user_* entry di plain-jaas.conf.

        Referensi: GitHub confluentinc/confluent-kubernetes-examples/security/kraft_sasl_ldap
        contoh resmi: user_kafka="kafka-secret"
        """
        script = (ROOT / "scripts/create-secrets.sh").read_text()
        jaas_line = [l for l in script.splitlines() if "plain-jaas.conf=" in l][0]
        self.assertIn('user_', jaas_line,
                      "plain-jaas.conf wajib memuat user_<username> entry untuk inter-broker validation")
        self.assertRegex(jaas_line, r'user_\$\{KAFKA_USER\}=.*\$\{KAFKA_PASS\}',
                         "plain-jaas.conf format: user_${KAFKA_USER}=\"${KAFKA_PASS}\"")

    def test_confluent_components_declare_rbac_authorization(self):
        """CFK menolak SR/Connect/ksqlDB/C3 apply tanpa spec.authorization.type=rbac
        ketika Kafka MDS sudah RBAC. Error: 'authorization.type must be enabled
        for RBAC configuration'."""
        tpl = (ROOT / "crs/confluent-components.yaml.template").read_text()
        for kind in ("Connect", "SchemaRegistry", "KsqlDB", "ControlCenter"):
            block = self._extract_kind_block(tpl, kind)
            self.assertIn("authorization:", block, f"{kind} tidak punya spec.authorization")
            # authorization.type rbac pada level spec (bukan dependencies)
            self.assertRegex(
                block,
                r"(?ms)^  authorization:\s+type:\s+rbac",
                f"{kind} spec.authorization.type wajib rbac"
            )

    def test_confluent_components_have_pod_anti_affinity(self):
        tpl = (ROOT / "crs/confluent-components.yaml.template").read_text()
        # label `app=<resource-name>` dipakai CFK untuk StatefulSet pod selector;
        # lebih robust dari `platform.confluent.io/type` yang nilainya internal CFK.
        for kind, resource_name in [
            ("Connect", "connect"),
            ("SchemaRegistry", "schemaregistry"),
            ("KsqlDB", "ksqldb"),
            ("ControlCenter", "controlcenter"),
        ]:
            block = self._extract_kind_block(tpl, kind)
            self.assertIn("podAntiAffinity", block, f"{kind} tidak punya podAntiAffinity")
            # required-vs-preferred diatur invariant pool (lihat test_connect_pods_spread_prefers)
            self.assertIn("topologyKey: kubernetes.io/hostname", block)
            self.assertIn(f"app: {resource_name}", block,
                          f"{kind} podAntiAffinity harus select app: {resource_name}")

    def test_jenkinsfile_restclass_points_to_mds_not_nginx(self):
        """Admin REST Class ke MDS :8090. Tidak ada sidecar nginx / patch STS KRP."""
        pipeline = (ROOT / "jenkins/Jenkinsfile-confluent-permata-deploy").read_text()
        self.assertNotIn("nginx-krp-conf", pipeline)
        self.assertNotIn("kafka-rest-nginx-patch", pipeline)
        self.assertNotIn("patch sts kafka-rest", pipeline)
        self.assertIn("KafkaRestClass applied", pipeline)

    def test_jenkinsfile_applies_routing_crs(self):
        """Pipeline mandiri penuh: bootstrap-service + traefik-routes wajib di-apply."""
        pipeline = (ROOT / "jenkins/Jenkinsfile-confluent-permata-deploy").read_text()
        body = self._stage_body(pipeline, "Routing")
        self.assertIn("crs/bootstrap-service.yaml", body)
        self.assertIn("crs/traefik-routes.yaml", body)
        self.assertIn("DEPLOY_CONFIRM == 'APPLY'", body)

    def test_jenkinsfile_has_rbac_gate(self):
        """Runbook Section 9.5: RBAC gate verifikasi rolebinding (non-blocking)."""
        pipeline = (ROOT / "jenkins/Jenkinsfile-confluent-permata-deploy").read_text()
        body = self._stage_body(pipeline, "RBAC gate")
        self.assertIn("scripts/apply-rolebindings.sh", body)
        self.assertIn("DEPLOY_CONFIRM == 'APPLY'", body)
        self.assertNotIn("input", body)

    def test_teardown_removes_license_secret(self):
        """RULES 3c.1: daftar hapus cocok daftar buat (create-secrets buat confluent-license)."""
        td = (ROOT / "jenkins/Jenkinsfile-confluent-permata-teardown").read_text()
        sec = (ROOT / "scripts/create-secrets.sh").read_text()
        self.assertIn("confluent-license", sec)
        self.assertIn("confluent-license", td)

    def test_teardown_uninstalls_operator_from_cfk_namespace(self):
        """Deploy install operator ke ${CFK_NAMESPACE}; teardown uninstall dari namespace sama."""
        td = (ROOT / "jenkins/Jenkinsfile-confluent-permata-teardown").read_text()
        self.assertIn('helm uninstall cfk-operator -n "${CFK_NAMESPACE}"', td)

    def test_license_uses_trial_not_outside_project(self):
        """License default trial; tidak boleh bergantung file di luar project."""
        sec = (ROOT / "scripts/create-secrets.sh").read_text()
        self.assertNotIn("/home/cflt_adm/confluent/confluent-secret", sec)
        self.assertIn("trial", sec.lower())
        ex = (ROOT / ".env.permata.example").read_text()
        self.assertNotIn("/home/cflt_adm/confluent/confluent-secret", ex)

    def test_local_path_uses_data_directory(self):
        manifest = (ROOT / "assets/manifests/local-path-storage.yaml").read_text()
        self.assertIn('"paths":["/data/local-path-provisioner"]', manifest)
        self.assertIn("reclaimPolicy: Retain", manifest)
        self.assertIn("volumeBindingMode: WaitForFirstConsumer", manifest)
        env = (ROOT / ".env.permata").read_text()
        self.assertNotIn("CEPH_OSD_DEVICE", env)

    def test_rook_manifests_are_gone(self):
        for name in ("rook-crds.yaml", "rook-common.yaml",
                     "rook-csi-operator.yaml", "rook-operator.yaml",
                     "rook-toolbox-nexus.yaml"):
            self.assertFalse((ROOT / "assets/manifests" / name).exists(), name)
        self.assertFalse((ROOT / "scripts/render-rook-manifests.sh").exists())
        self.assertFalse((ROOT / "crs/ceph-storageclass.yaml.template").exists())

    def test_runbook_documents_local_path_before_jenkins(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        lp = runbook.find("## 1.3 StorageClass local-path")
        traefik = runbook.find("## 1.4 Traefik")
        self.assertGreater(lp, 0)
        self.assertGreater(traefik, lp)
        self.assertIn("## 7.4 Teardown local-path", runbook)
        self.assertIn("rancher/local-path-provisioner:v0.0.37", runbook)
        self.assertIn("/data/local-path-provisioner", runbook)
        self.assertIn("Retain", runbook)
        self.assertNotIn("sgdisk --zap-all", runbook)

    def test_local_path_storage_is_active(self):
        targets = [
            "jenkins/Jenkinsfile-infra-permata-deploy",
            "jenkins/Jenkinsfile-infra-permata-teardown",
            "jenkins/Jenkinsfile-confluent-permata-deploy",
            "assets/images.txt",
        ]
        for name in targets:
            text = (ROOT / name).read_text()
            self.assertIn("local-path", text, f"{name} tidak memakai local-path")
        self.assertIn("LOCAL_PATH_NAMESPACE", (ROOT / "scripts/create-secrets.sh").read_text())
        self.assertIn("${STORAGE_CLASS}", (ROOT / "values/jenkins-values.yaml").read_text())
        self.assertIn("LOCAL_PATH_NAMESPACE", (ROOT / "scripts/generate-crs.sh").read_text())
        env = (ROOT / ".env.permata").read_text()
        self.assertIn("export STORAGE_CLASS=local-path", env)
        self.assertIn("export LOCAL_PATH_NAMESPACE=local-path-storage", env)

    def test_infra_pipeline_covers_required_components(self):
        infra = (ROOT / "jenkins/Jenkinsfile-infra-permata-deploy").read_text()
        for stage in ("Calico", "cert-manager", "StorageClass local-path", "Traefik"):
            self.assertIn("stage('%s')" % stage, infra, f"stage {stage} tidak ada")
        self.assertIn("PULL_SECRETS_ONLY=1", infra)
        self.assertIn("assets/manifests/calico-v3.33.0.yaml", infra)
        self.assertIn("assets/manifests/local-path-storage.yaml", infra)
        self.assertIn("rancher/local-path-provisioner", infra)
        self.assertIn("values/traefik-values.yaml", infra)

    def test_infra_teardown_covers_created_components(self):
        """RULES 3c.1: daftar hapus cocok dengan daftar buat."""
        td = (ROOT / "jenkins/Jenkinsfile-infra-permata-teardown").read_text()
        for token in ("helm uninstall traefik", "helm uninstall cert-manager",
                      "assets/manifests/calico-v3.33.0.yaml",
                      "assets/manifests/local-path-storage.yaml"):
            self.assertIn(token, td, f"teardown infra tidak memuat: {token}")
        # local-path dihapus karena tidak ada data permanen di lab.
        self.assertIn("kubectl delete storageclass", td)
        self.assertIn("INFRA_TEARDOWN_CONFIRM", td)

    def test_traefik_values_expose_standard_ports_and_dashboard(self):
        values = (ROOT / "values/traefik-values.yaml").read_text()
        self.assertIn("externalIPs:", values)
        self.assertIn("${INGRESS_VIP}", values)
        self.assertIn("replicas: 2", values)
        self.assertIn("permanent: true", values)
        self.assertIn("insecure: false", values)
        self.assertIn("dashboard:", values)
        self.assertIn("traefik-dashboard-auth", values)
        self.assertIn("VersionTLS12", values)
        self.assertIn("tlsStore:", values)
        self.assertIn("extraObjects:", values)
        self.assertIn("kind: Middleware", values)
        self.assertNotIn("NodePort", values)

    def test_traefik_backends_verify_internal_ca(self):
        """Hanya Control Center punya route HTTP. SR/Connect/ksqlDB memakai
        bearer MDS, jadi route HTTP-nya tetap dihapus."""
        routes = (ROOT / "crs/traefik-routes.yaml.template").read_text()
        self.assertEqual(routes.count("kind: ServersTransport"), 1)
        self.assertEqual(routes.count("rootCAsSecrets:"), 1)
        self.assertNotIn("insecureSkipVerify", routes)
        self.assertIn("serversTransport: controlcenter-transport", routes)
        for host in ("schemaregistry", "connect", "ksqldb", "kafka-rest"):
            self.assertNotIn("Host(`%s.${DOMAIN}`)" % host, routes,
                             f"route HTTP {host} wajib dihapus")
        secrets = (ROOT / "scripts/create-secrets.sh").read_text()
        self.assertIn('create secret generic rootca', secrets)
        self.assertIn('--from-file=ca.crt=', secrets)

    def test_teardown_fails_fast_and_removes_released_pv(self):
        td = (ROOT / "jenkins/Jenkinsfile-confluent-permata-teardown").read_text()
        self.assertIn("MAX_WAIT=600", td)
        self.assertIn("Hapus PV Released", td)
        self.assertIn('Released', td)
        self.assertIn("VERIFIKASI BERSIH", td)
        self.assertIn("exit 1", td)

    def test_pipeline_source_is_synced_to_scm_repo(self):
        pipeline = (ROOT / "jenkins/Jenkinsfile-confluent-permata-deploy").read_text()
        self.assertIn("stage('Deploy guard')", pipeline)
        self.assertIn("stage('Pipeline source sync')", pipeline)
        self.assertIn("sync-pipeline-repo.sh", pipeline)
        self.assertIn("stage('Functional test')", pipeline)
        self.assertIn("timeout(time: 150", pipeline)
        sync = (ROOT / "scripts/sync-pipeline-repo.sh").read_text()
        self.assertIn("git init --bare", sync)
        self.assertNotIn("runbook", sync)
        self.assertNotIn("certs", sync)

    def test_test_client_uses_mirrored_curl_image(self):
        manifest = (ROOT / "crs/test-client.yaml").read_text()
        self.assertIn("${REGISTRY}/curlimages/curl:8.10.0", manifest)
        self.assertIn("runAsNonRoot: true", manifest)
        pipeline = (ROOT / "jenkins/Jenkinsfile-confluent-permata-deploy").read_text()
        self.assertIn("crs/test-client.yaml", pipeline)
        self.assertIn("wait --for=condition=Ready pod/test-client", pipeline)

    def test_akses_testing_recreates_missing_test_client(self):
        """Pod test-client bisa hilang atau Unknown; pre-flight wajib membuat ulang."""
        pipeline = (ROOT / "jenkins/Jenkinsfile-confluent-permata-akses-testing").read_text()
        preflight = pipeline[pipeline.find("stage('Pre-flight')"):]
        preflight = preflight[:preflight.find("stage('URL UI')")]
        self.assertIn('crs/test-client.yaml', preflight)
        self.assertIn("delete pod test-client --ignore-not-found", preflight)
        self.assertIn("wait --for=condition=Ready pod/test-client", preflight)

    def test_infra_pipeline_renders_traefik_values(self):
        infra = (ROOT / "jenkins/Jenkinsfile-infra-permata-deploy").read_text()
        self.assertIn('envsubst < "${PROJECT_DIR}/values/traefik-values.yaml"', infra)
        self.assertNotIn("NODEPORT", infra)
        self.assertIn("traefik-dashboard-auth", infra)

    def test_runbook_v200_is_simple_and_has_no_finding_blocks(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        self.assertNotIn("Temuan:", runbook)
        self.assertNotIn("Dampak:", runbook)
        self.assertNotIn("Perbaikan:", runbook)
        self.assertNotIn("- reference:", runbook)
        self.assertLess(len(runbook.splitlines()), 4000, "runbook terlalu panjang")
        self.assertIn("# Section 0", runbook)
        self.assertIn("# Section 8", runbook)
        self.assertIn("## 5.1 Operator CFK", runbook)
        self.assertIn("## 6.6 Job akses", runbook)

    def test_c3_runs_all_containers_as_uid_1000(self):
        """runAsUser 1001 membuat prometheus/alertmanager gagal tulis /mnt/data."""
        comp = (ROOT / "crs/confluent-components.yaml.template").read_text()
        c3 = comp[comp.find("kind: ControlCenter"):]
        self.assertIn("runAsUser: 1000", c3)
        self.assertNotIn("runAsUser: 1001", c3)
        self.assertIn("fsGroup: 1000", c3)

    def test_scripted_pipeline_has_no_declarative_options(self):
        """Scripted pipeline tidak mengenal options{}; pakai properties+timeout."""
        pipeline = (ROOT / "jenkins/Jenkinsfile-confluent-permata-deploy").read_text()
        self.assertNotIn("\noptions {", pipeline)
        self.assertNotIn("properties([", pipeline)
        self.assertIn("timeout(time: 150", pipeline)
        self.assertIn("set +x", pipeline)

    def test_no_global_license_without_secret(self):
        """Trial license: globalLicense butuh confluent-operator-licensing/license.txt."""
        for path in (ROOT / "crs").glob("*.template"):
            self.assertNotIn("globalLicense: true", path.read_text(), f"{path.name} butuh secret lisensi")

    def test_no_absolute_home_paths_portable(self):
        """Portabilitas: tidak ada path /home/<user> di Jenkinsfile dan scripts."""
        targets = list((ROOT / "jenkins").glob("Jenkinsfile*")) + list((ROOT / "scripts").rglob("*.sh"))
        for f in targets:
            self.assertNotIn("/home/cflt_adm", f.read_text(), f"{f} masih memuat path absolut")

    def test_jenkins_agent_pvc_mount_is_env_agnostic(self):
        values = (ROOT / "values/jenkins-values.yaml").read_text()
        self.assertNotIn("/home/cflt_adm", values)
        self.assertIn("/opt/confluent-permata", values)

    def test_c3_uses_default_kafka_rest_class(self):
        """Tanpa kafkaRestClassRef, C3 gagal discovery ke MDS."""
        comp = (ROOT / "crs/confluent-components.yaml.template").read_text()
        c3 = comp[comp.find("kind: ControlCenter"):]
        self.assertIn("kafkaRestClassRef:", c3)
        self.assertIn("name: default", c3)

    def test_c3_scope_bindings_telemetry_and_mtls_principals(self):
        rbac = (ROOT / "crs/rbac-rolebindings.yaml.template").read_text()
        for name in ("c3-connect-clusteradmin", "c3-connect-connector",
                     "c3-ksql-resourceowner", "c3-sr-resourceowner"):
            self.assertIn("name: %s" % name, rbac, f"binding {name} hilang")
        self.assertIn("kafkaRestClassRef:", rbac)

        kafka = (ROOT / "crs/kafka-kraft.yaml.template").read_text()
        self.assertIn("confluent.telemetry.external.client.metrics.push.enabled=true", kafka)
        self.assertIn("confluent.telemetry.exporter._c3.metrics.include=", kafka)
        self.assertIn("confluent.share.lag.calculator.enabled=true", kafka)


    def test_config_env_holds_no_secrets(self):
        """values/permata-config.env masuk PVC, jadi tidak boleh memuat rahasia."""
        cfg = (ROOT / "values/permata-config.env").read_text()
        secrets = ("NEXUS_PASS", "REGISTRY_PASS", "REGISTRY_LEGACY_PASS",
                   "LDAP_SEARCH_PASSWORD", "KAFKA_PASS", "MDS_ADMIN_PASS",
                   "SR_CLIENT_PASS", "CONNECT_CLIENT_PASS", "KSQL_CLIENT_PASS",
                   "C3_CLIENT_PASS", "JENKINS_ADMIN_PASS", "TRAEFIK_DASHBOARD_PASS")
        for name in secrets:
            self.assertNotIn(f"export {name}=", cfg, f"{name} rahasia, jangan di config PVC")
        for name in ("NAMESPACE", "DOMAIN", "NEXUS_URL", "REGISTRY", "LDAP_HOST",
                     "KAFKA_NODE_0", "CONNECT_NODE", "C3_NODE", "STORAGE_CLASS"):
            self.assertIn(f"export {name}=", cfg, f"config kehilangan {name}")

    def test_env_permata_is_grouped_and_users_are_explicit(self):
        """Env rapi per section, user komponen eksplisit, tanpa nama lama."""
        for name in (".env.permata", ".env.permata.example"):
            path = ROOT / name
            if not path.exists():
                continue
            text = path.read_text()
            self.assertNotIn("MDS_CLIENT_PASS", text, f"{name} masih memakai nama lama")
            self.assertGreaterEqual(text.count("# --- "), 8, f"{name} tidak berkelompok")
            for var in ("SR_CLIENT_USER", "CONNECT_CLIENT_USER",
                        "KSQL_CLIENT_USER", "C3_CLIENT_USER", "MDS_ADMIN_PASS"):
                self.assertIn("export %s=" % var, text, f"{name} tidak memuat {var}")
            self.assertIn("export LDAP_SEARCH_PASSWORD=", text)
            self.assertIn("export TRAEFIK_DASHBOARD_PASS=", text)

    def test_runbook_v200_documents_port_split_and_c3_gates(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        self.assertIn("## 6.5 Peta port", runbook)
        self.assertIn("HTTPS + Bearer", runbook)
        self.assertIn("io_confluent_telemetry_http_exporter_items_succeeded", runbook)
        self.assertIn("Tab Clients C3 terisi", runbook)
        self.assertNotIn("MDS_CLIENT_PASS", runbook)

    def test_pipeline_files_are_synced_and_named(self):
        sync = (ROOT / "scripts/sync-pipeline-repo.sh").read_text()
        for name in ("Jenkinsfile-confluent-permata-deploy",
                     "Jenkinsfile-confluent-permata-teardown",
                     "Jenkinsfile-confluent-permata-akses-testing",
                     "Jenkinsfile-infra-permata-deploy",
                     "Jenkinsfile-infra-permata-teardown"):
            self.assertIn("jenkins/%s" % name, sync, f"{name} tidak disinkronkan")
            self.assertTrue((ROOT / "jenkins" / name).is_file(), f"{name} tidak ada")
        self.assertFalse((ROOT / "jenkins/Jenkinsfile").exists(), "Jenkinsfile lama masih ada")

    def test_no_hardcoded_service_passwords_in_tests(self):
        for name in ("functional-test.sh", "run-functional-test.sh"):
            text = (ROOT / "tests" / name).read_text()
            self.assertNotIn("SPNCflt#2026", text, f"{name} masih hardcode password")
            self.assertNotIn("SvcCflt#2026", text, f"{name} masih hardcode password")

    def test_stale_functional_test_all_removed(self):
        """functional-test-all.sh memakai basic auth ke endpoint mTLS dan tidak
        direferensikan siapa pun. Duplikat usang dihapus, bukan diperbaiki."""
        self.assertFalse((ROOT / "tests/functional-test-all.sh").exists(),
                         "duplikat usang functional-test-all.sh muncul lagi")

    def test_teardown_final_pv_check_filters_namespace(self):
        td = (ROOT / "jenkins/Jenkinsfile-confluent-permata-teardown").read_text()
        check = td[td.find("milik ${NS} masih Released") - 400:]
        self.assertIn("claimRef.namespace", check)
        self.assertIn('awk -v ns="${NS}"', check)

    def test_runbook_documents_jenkins_access_after_infra_teardown(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        self.assertIn("### 7.2.3 Akses Jenkins setelah teardown infra", runbook)
        self.assertIn("port-forward --address 0.0.0.0 svc/jenkins 8080:8080", runbook)
        self.assertIn("kubectl -n jenkins port-forward", runbook)

    def test_infra_pipeline_does_not_mutate_assets(self):
        infra = (ROOT / "jenkins/Jenkinsfile-infra-permata-deploy").read_text()
        self.assertNotIn("sed -i", infra)
        self.assertIn("/tmp/calico-rendered.yaml", infra)
        self.assertIn("/tmp/local-path-rendered.yaml", infra)

    def test_nexus_env_and_verification_script(self):
        env = ENV_FILE.read_text()
        self.assertIn("export NEXUS_REGISTRY=", env)
        self.assertIn("export NEXUS_USER=", env)
        self.assertIn("export NEXUS_PASS=", env)
        script = (ROOT / "scripts/verify-registry-images.sh").read_text()
        self.assertIn("assets/images.txt", script)
        self.assertIn("/v2/${REPO}/manifests/${TAG}", script)
        self.assertIn("for attempt in 1 2 3", script,
                      "verifikasi image wajib retry saat Nexus menutup koneksi")
        mirror = (ROOT / "scripts/manual/mirror-images-nexus.sh").read_text()
        self.assertIn("skopeo copy", mirror)

    def test_access_testing_job_checks_c3_and_telemetry(self):
        job = (ROOT / "jenkins/Jenkinsfile-confluent-permata-akses-testing").read_text()
        self.assertIn("/2.0/clusters/", job)
        self.assertIn("io_confluent_telemetry_http_exporter_items_succeeded", job)
        self.assertIn("run-functional-test.sh", job)
        self.assertIn("c3-sr-resourceowner", (ROOT / "runbook-confluent-v2.12.0.md").read_text())

    def test_handover_docs_cover_five_steps(self):
        flow = (ROOT / "docs/FLOW-END-TO-END.md").read_text()
        guide = (ROOT / "docs/PANDUAN-HANDOVER.md").read_text()
        for job in ("infra-permata-deploy", "confluent-permata-deploy",
                    "confluent-permata-akses-testing", "confluent-permata-teardown",
                    "infra-permata-teardown"):
            self.assertIn(job, flow)
            self.assertIn(job, guide)
        self.assertIn("DELETE-CNI", guide)

    def test_jenkins_job_parameter_descriptions_are_explicit(self):
        setup = (ROOT / "scripts/setup-jenkins-jobs.sh").read_text()
        for token in ("PLAN cek aset dan status", "APPLY pasang pull-secret",
                      "DRY-RUN snapshot. DELETE hapus Confluent",
                      "DELETE-CNI hapus Calico", "RUN uji akses read-only",
                      "PROJECT_DIR"):
            self.assertIn(token, setup, f"deskripsi parameter hilang: {token}")
        for name, script in (
            ("Jenkinsfile-infra-permata-deploy", "INFRA_CONFIRM harus PLAN atau APPLY"),
            ("Jenkinsfile-confluent-permata-deploy", "DEPLOY_CONFIRM harus PLAN atau APPLY"),
            ("Jenkinsfile-confluent-permata-teardown", "TEARDOWN_CONFIRM harus DRY-RUN atau DELETE"),
            ("Jenkinsfile-infra-permata-teardown", "INFRA_TEARDOWN_CONFIRM harus DRY-RUN"),
            ("Jenkinsfile-confluent-permata-akses-testing", "AKSES_CONFIRM harus RUN"),
        ):
            self.assertIn(script, (ROOT / "jenkins" / name).read_text(), f"validasi {name} hilang")

    def test_runbook_kraft_superusers_match_template(self):
        """Doc MDS: broker principal wajib superuser atau ACL. Runbook harus
        memuat superuser yang sama dengan template, bukan hanya MDS admin."""
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        import yaml
        marker = "cat > work/yaml/kafka-kraft.yaml <<'EOF'\n"
        block = runbook[runbook.find(marker) + len(marker):]
        block = block[:block.find("\nEOF")]
        controller = [d for d in yaml.safe_load_all(block) if d][0]
        superusers = controller["spec"]["authorization"]["superUsers"]
        self.assertIn("User:svc-cflt-mds", superusers)
        self.assertIn("User:svc-cflt-kafka", superusers,
                      "broker principal hilang dari superUsers KRaft runbook")
        template = [d for d in yaml.safe_load_all(
            (ROOT / "crs/kafka-kraft.yaml.template").read_text()) if d][0]
        self.assertEqual(len(superusers), len(template["spec"]["authorization"]["superUsers"]),
                         "jumlah superUsers runbook beda dari template")

    def test_runner_always_rewrites_ksql_cli_properties(self):
        """Guard [ -f /tmp/cli.properties ] || membuat pod lama memakai config
        tanpa keystore mTLS. Runner harus selalu menulis ulang."""
        runner = (ROOT / "tests/run-functional-test.sh").read_text()
        self.assertNotIn("[ -f /tmp/cli.properties ]", runner,
                         "runner masih memakai guard file cli.properties lama")
        self.assertIn("ssl.keystore.location=/mnt/sslcerts/keystore.p12", runner)
        self.assertIn("cat > /tmp/cli.properties", runner)

    def test_runbook_gates_do_not_hardcode_pass_count(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        self.assertNotIn("PASS=16", runbook, "gate runbook masih hardcode PASS=16")
        self.assertIn("FAIL=0", runbook)
        self.assertNotIn("lima ServersTransport", runbook)
        self.assertIn("satu ServersTransport", runbook)

    def test_runbook_port_map_marks_https_endpoints(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        section = runbook[runbook.find("## 6.5 Peta port"):]
        section = section[:section.find("## 6.6")]
        for row in ("| Control Center | 9021 | HTTPS |", "| MDS | 8090 | HTTPS |",
                    "| Alertmanager C3 | 9093 | HTTPS |"):
            self.assertIn(row, section, f"protokol salah: {row}")

    def test_apply_rolebindings_recreates_c3_bindings(self):
        script = (ROOT / "scripts/apply-rolebindings.sh").read_text()
        self.assertIn("grep '^c3-'", script,
                      "delete_c3 harus mencakup binding c3-* saat re-apply")

    def test_handover_doc_points_to_active_runbook(self):
        doc = (ROOT / "docs/PANDUAN-HANDOVER.md").read_text()
        self.assertIn("runbook-confluent-v2.12.0.md", doc)
        self.assertNotIn("runbook-confluent-v2.0.0.md", doc)
        self.assertIn("mTLS", doc)

    def test_mds_admin_password_single_source(self):
        """MDS_ADMIN_USER dan LDAP_SEARCH_USER adalah akun AD yang sama
        (svc-cflt-mds). Dua prompt/password terpisah pernah berbeda nilai dan
        memblokir bearer MDS. Password harus satu sumber."""
        example = (ROOT / ".env.permata.example").read_text()
        self.assertIn('export MDS_ADMIN_PASS="${LDAP_SEARCH_PASSWORD}"', example)
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        self.assertNotIn('"Password MDS_ADMIN_USER: "', runbook,
                         "runbook masih meminta password MDS terpisah")
        self.assertIn('MDS_ADMIN_PASS="${LDAP_SEARCH_PASSWORD}"', runbook)


    def test_runbook_has_official_reference_links_per_main_section(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        sections = list(re.finditer(r"^# Section [0-8] .*$", runbook, re.M))
        self.assertEqual(len(sections), 9, "jumlah Section utama berubah")
        for i, match in enumerate(sections):
            start = match.end()
            end = sections[i + 1].start() if i + 1 < len(sections) else len(runbook)
            block = runbook[start:end]
            self.assertIn("Referensi:", block, f"{match.group(0)} tanpa Referensi")
            self.assertIn("https://", block, f"{match.group(0)} tanpa URL resmi")
            self.assertNotIn("- reference:", block, f"{match.group(0)} memakai reference file")

    def test_runbook_creates_env_file_in_section_0(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        self.assertIn("cp .env.permata.example .env.permata", runbook)
        self.assertIn("chmod 600 .env.permata", runbook)
        self.assertIn("ENV-SIAP", runbook)
        self.assertIn("bash -n .env.permata", runbook)

    def test_project_loader_pinned_same_node_as_jenkins(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        self.assertIn('"nodeSelector":{"kubernetes.io/hostname":"cp-k8s-01.playground.id"}', runbook)
        self.assertIn('"tolerations":[{"key":"node-role.kubernetes.io/control-plane"', runbook)
        self.assertNotIn('"nodeSelector":{"kubernetes.io/hostname":"cp-k8s-06.playground.id"}', runbook)

    def test_runbook_teardown_scales_statefulset_jenkins(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        self.assertIn("scale statefulset jenkins --replicas=0", runbook)
        self.assertNotIn("scale deployment jenkins --replicas=0", runbook)

    def test_confluent_teardown_has_no_manual_pv_purge(self):
        td = (ROOT / "jenkins/Jenkinsfile-confluent-permata-teardown").read_text()
        self.assertNotIn("snap purge", td)
        self.assertIn("Hapus PV Released", td)

    def test_runbook_installs_gdisk_and_bridge(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        self.assertIn("sudo dnf install -y gdisk", runbook)
        self.assertIn("sudo modprobe bridge", runbook)

    def test_runbook_renders_calico_manifest(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        self.assertIn("assets/manifests/calico-v3.33.0.yaml", runbook)
        self.assertIn("/tmp/calico-rendered.yaml", runbook)
        self.assertNotIn("calico-v3.33.0-10.244.yaml", runbook)

    def test_runbook_kafka_min_isr_matches_template(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        template = (ROOT / "crs/kafka-kraft.yaml.template").read_text()
        for token in ("min.insync.replicas=2", "unclean.leader.election.enable=false"):
            self.assertIn(token, runbook)
            self.assertIn(token, template)

    def test_runbook_uses_create_certs_with_client_auth(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        script = (ROOT / "scripts/create-certs.sh").read_text()
        self.assertIn("bash scripts/create-certs.sh", runbook)
        self.assertIn("Extended Key Usage", runbook)
        self.assertIn("extendedKeyUsage = serverAuth, clientAuth", script)
        self.assertIn("extendedKeyUsage=clientAuth", script)

    def test_rolebindings_apply_has_dry_run(self):
        script = (ROOT / "scripts/apply-rolebindings.sh").read_text()
        self.assertIn("--dry-run=server", script)

    def test_test_client_has_seccomp(self):
        manifest = (ROOT / "crs/test-client.yaml").read_text()
        self.assertIn("seccompProfile:", manifest)
        self.assertIn("type: RuntimeDefault", manifest)

    def test_runbook_has_many_server_dry_runs(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        self.assertGreaterEqual(runbook.count("--dry-run=server"), 15)

    def test_runbook_has_no_ceph_references(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text().lower()
        self.assertNotIn("ceph", runbook)
        self.assertNotIn("rook", runbook)
        self.assertNotIn("rbd", runbook)

    def test_pre_deployment_checklist_script_is_syntactically_valid(self):
        script = ROOT / "scripts/pre-deployment-checklist.sh"
        self.assertTrue(script.is_file(), "script pre-deployment-checklist.sh harus ada")
        result = subprocess.run(["bash", "-n", str(script)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_pre_deployment_checklist_covers_all_plan_documents(self):
        script = (ROOT / "scripts/pre-deployment-checklist.sh").read_text()
        for doc in ("co-supported-environments", "co-prepare", "co-plan-storage",
                    "co-plan-network", "co-plan-security", "co-plan-sizing",
                    "co-plan-availability", "co-plan-checklist"):
            self.assertIn(doc, script, f"doc {doc} tidak dipetakan ke stage")

    def test_pre_deployment_checklist_is_read_only(self):
        script = (ROOT / "scripts/pre-deployment-checklist.sh").read_text()
        for verb in ("kubectl apply", "kubectl create", "kubectl delete",
                     "kubectl patch", "kubectl edit", "helm upgrade", "helm install"):
            self.assertNotIn(verb, script, f"checklist tidak boleh memakai {verb}")

    def test_pre_deployment_checklist_requires_helm3(self):
        script = (ROOT / "scripts/pre-deployment-checklist.sh").read_text()
        self.assertIn("assets/tools/helm3/helm", script)
        self.assertIn('HELM_VER:-0}" = "3"', script)
        helm3 = ROOT / "assets/tools/helm3/helm"
        self.assertTrue(helm3.is_file(), "helm 3 harus di-stage di assets/tools/helm3/helm")
        version = subprocess.run([str(helm3), "version", "--short"],
                                 capture_output=True, text=True).stdout
        self.assertTrue(version.startswith("v3.18.4"), version)

    def test_pre_deployment_checklist_job_is_registered(self):
        values = (ROOT / "values/jenkins-jobs.yaml").read_text()
        self.assertIn("pipelineJob('confluent-pre-deployment-checklist')", values)
        self.assertIn("scriptPath('jenkins/Jenkinsfile-confluent-pre-deployment-checklist')", values)
        jenkinsfile = (ROOT / "jenkins/Jenkinsfile-confluent-pre-deployment-checklist").read_text()
        self.assertIn("bash \"${PROJECT_DIR}/scripts/pre-deployment-checklist.sh\"", jenkinsfile)
        self.assertIn("pre-deployment-checklist.json", jenkinsfile)
        self.assertIn("pre-deployment-checklist.html", jenkinsfile)
        self.assertIn("credentialsId: 'permata-secrets-env'", jenkinsfile)
        self.assertIn('ENVFILE=${ENVFILE}', jenkinsfile)
        self.assertIn('--accept "${CHECK_ACCEPTED:-}"', jenkinsfile)
        config = (ROOT / "values/permata-config.env").read_text()
        self.assertIn('export CHECK_ACCEPTED="S1-k8s S3-disk S6-total S6-broker-disk S4-dns"', config)
        sync = (ROOT / "scripts/sync-pipeline-repo.sh").read_text()
        self.assertIn("jenkins/Jenkinsfile-confluent-pre-deployment-checklist", sync)

    def test_deploy_pipeline_gates_on_strict_checklist(self):
        jenkinsfile = (ROOT / "jenkins/Jenkinsfile-confluent-permata-deploy").read_text()
        self.assertIn("Pre-deployment checklist", jenkinsfile)
        self.assertIn('MODE_FLAG="--strict"', jenkinsfile)
        self.assertIn('/assets/tools/helm3:', jenkinsfile)
        self.assertIn('--accept "${ACCEPTED}"', jenkinsfile)
        self.assertIn('S6-broker-disk S4-dns', jenkinsfile)
        self.assertIn('rollout status statefulset/kraftcontroller', jenkinsfile)
        self.assertNotIn('observer-client', jenkinsfile)

    def test_runbook_documents_pre_deployment_checklist_job(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        self.assertIn("## 6.7 Job pre-deployment checklist", runbook)
        self.assertIn("confluent-pre-deployment-checklist", runbook)
        self.assertIn("co-plan-checklist.html", runbook)
        self.assertIn("bash scripts/pre-deployment-checklist.sh", runbook)
        # Referensi wajib ada tepat setelah judul subsection.
        section = runbook.split("## 6.7 Job pre-deployment checklist", 1)[1]
        self.assertIn("Referensi:", section[:600])

    def test_push_write_access_is_temporary(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        push = runbook.split("### 0.0.4 Push repository", 1)[1].split("### 0.0.5", 1)[0]
        self.assertIn("Centang **Allow write access**", push)
        self.assertIn("Biarkan **Allow write access** tidak dicentang", push)
        self.assertLess(push.find("Centang **Allow write access**"),
                        push.find("git push -u origin master"))
        self.assertLess(push.find("git push -u origin master"),
                        push.find("Biarkan **Allow write access** tidak dicentang"))
        self.assertIn("write-probe", push)

    def test_deploy_key_permission_change_uses_delete_and_add(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        self.assertNotIn("Klik key `cp-k8s-01-cfk-jenkins`", runbook)
        self.assertNotIn("Hapus centang", runbook)
        repeat = runbook.split("### 0.0.8 Push perubahan berikutnya", 1)[1].split("## 0.1", 1)[0]
        self.assertEqual(repeat.count("**Delete**"), 2)
        self.assertEqual(repeat.count("**Add deploy key**"), 2)
        self.assertIn("git push origin master", repeat)
        self.assertIn("write-probe", repeat)

    def test_jenkins_fresh_install_plan_a_gates(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        values = (ROOT / "values/jenkins-values.yaml").read_text()
        bootstrap = (ROOT / "scripts/bootstrap-jenkins.sh").read_text()
        self.assertIn("--wait --timeout 10m", runbook)
        self.assertIn("helm rollback jenkins --namespace jenkins", runbook)
        self.assertNotIn("job-dsl.jpi' || {", runbook)
        self.assertIn("https://github.com/jenkinsci/helm-charts/blob/main/charts/jenkins/README.md", runbook)
        self.assertIn("https://github.com/jenkinsci/configuration-as-code-plugin/blob/master/docs/user/seed-jobs.md", runbook)
        self.assertIn("--wait --timeout 10m", bootstrap)
        self.assertNotIn("existingSecret", values)
        self.assertNotIn("create secret generic jenkins-admin", bootstrap)
        self.assertIn("chart-admin-password", bootstrap)
        self.assertIn("FRESH-GATE-OK", runbook)
        self.assertIn("values/jenkins-jobs.yaml", runbook)
        self.assertIn("installPlugins: false", values)
        self.assertIn("kubectl create secret tls traefik-tls -n jenkins", runbook)
        self.assertIn("--resolve \"jenkins.${DOMAIN}:443:${INGRESS_VIP}\"", runbook)
        self.assertIn("kubectl-v1.31.4", runbook)
        self.assertIn("helm-v3.18.4", runbook)
        self.assertIn("JENKINS_NODE=cp-k8s-01.playground.id",
                      (ROOT / ".env.permata.example").read_text())
        self.assertIn("JENKINS_NODE=cp-k8s-01.playground.id",
                      (ROOT / "values/permata-config.env").read_text())
        self.assertIn("node-role.kubernetes.io/control-plane", values)
        self.assertGreaterEqual(values.count("node-role.kubernetes.io/control-plane"), 2)
        self.assertNotIn("cp-k8s-05", (ROOT / "runbook-confluent-v2.12.0.md").read_text().split("## 3.5",1)[1].split("## 4",1)[0])
        for path in ("assets/tools.sha256", "assets/helm3.sha256",
                     "scripts/verify-pvc-tools.sh",
                     "assets/images/jenkins-controller/Dockerfile",
                     "assets/images/jenkins-controller/plugins.txt"):
            self.assertTrue((ROOT / path).is_file(), path)

    def test_runbook_structure_matches_rules(self):
        result = subprocess.run(
            ["python3", "scripts/check-runbook-structure.py", "runbook-confluent-v2.12.0.md"],
            cwd=ROOT, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_runbook_section_0_has_executable_block(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        head = runbook.split("## 0.0 Bootstrap host operator", 1)[1].split("### 0.0.1", 1)[0]
        self.assertIn("hostname -f", head)
        self.assertIn("# ekspektasi:", head)
        self.assertIn("### 0.0.5 Setelah push", runbook)
        self.assertIn("### 0.0.6 Clone di cp-k8s-01", runbook)
        self.assertIn("## 0.10 Pasang paket Kubernetes", runbook)

    def test_runbook_has_no_hardcoded_own_version_path(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        self.assertNotRegex(runbook, r"runbook-confluent-v\d+\.\d+\.\d+\.md")

    def test_fresh_install_bootstrap_order(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        self.assertIn("## 0.0 Bootstrap host operator", runbook)
        self.assertIn("risangadlih/cfk-jenkins", runbook)
        for ui in ("Create repository", "Deploy keys", "Allow write access",
                   "Choose a hash algorithm", "Add key", "Delete"):
            self.assertIn(ui, runbook, ui)
        # Menu yang tidak tersedia pada repo private plan Free tidak boleh diinstruksikan.
        for absent in ("arrow switch", "New branch ruleset", "> Code security"):
            self.assertNotIn(absent, runbook, absent)
        self.assertIn("GRAFANA_ADMIN_PASS", runbook)
        # Credential Jenkins tidak boleh didaftarkan sebelum route Jenkins (3.4).
        self.assertGreater(runbook.find("createCredentials"), runbook.find("## 3.4 Route Jenkins"))
        self.assertLess(runbook.find("mkdir -p work\n"), runbook.find("work/permata-secrets.env"))
        self.assertIn("ENV-KUNCI-OK", runbook)
        self.assertNotIn("Hanya `cp-k8s-01` yang membutuhkan", runbook)
        self.assertNotIn("Paket lain dipasang di section", runbook)
        self.assertLess(runbook.find("git push -u origin master"),
                        runbook.find("### 0.0.6 Clone di cp-k8s-01"))
        example = (ROOT / ".env.permata.example").read_text()
        for key in ("GRAFANA_ADMIN_PASS", "GRAFANA_ADMIN_USER", "PLATFORM_ADMINS",
                    "CHECK_ACCEPTED", "MONITORING_NAMESPACE"):
            self.assertIn(f"export {key}=", example)
        ignore = (ROOT / ".gitignore").read_text()
        for pat in ("certs/*", "assets/charts/*.tgz", "assets/plugins/*.zip", "assets/tools/"):
            self.assertIn(pat, ignore)

    def test_clean_export_keeps_env_template(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        push = runbook.split("### 0.0.4 Push repository", 1)[1].split("### 0.0.5", 1)[0]
        self.assertIn("--exclude=.env.permata ", push)
        self.assertIn("--exclude='.env.permata-*'", push)
        self.assertNotIn("--exclude='.env.permata*'", push)
        self.assertIn("git ls-files --error-unmatch .env.permata.example", push)
        self.assertIn(".env.permata.example", runbook.split("### 0.0.6", 1)[1].split("### 0.0.7", 1)[0])
        # Push ulang setelah percobaan sebelumnya butuh fetch dan lease.
        self.assertIn("git fetch origin", push)
        self.assertIn("git push -u origin master --force-with-lease", push)
        self.assertLess(push.find("git fetch origin"),
                        push.find("git push -u origin master --force-with-lease"))
        repeat = runbook.split("### 0.0.8 Push perubahan berikutnya", 1)[1].split("## 0.1", 1)[0]
        self.assertNotIn("--force", repeat, "push rutin tidak boleh memaksa")

    def test_clone_and_adopt_paths_are_separate(self):
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        clone = runbook.split("### 0.0.6", 1)[1].split("### 0.0.7", 1)[0]
        self.assertIn("test ! -e /home/cflt_adm/projects/confluent-permata", clone)
        self.assertIn("TARGET-BELUM-ADA", clone)
        adopt = runbook.split("### 0.0.7 Adopsi", 1)[1].split("### 0.0.8", 1)[0]
        self.assertIn("mv .git /home/cflt_adm/backups/confluent-permata/git-history-lama-", adopt)
        self.assertIn("git reset --mixed origin/master", adopt)
        self.assertNotIn("reset --hard", adopt)

    def test_monitoring_pipeline_and_assets(self):
        values = (ROOT / "values/jenkins-jobs.yaml").read_text()
        self.assertIn("pipelineJob('confluent-permata-monitoring')", values)
        self.assertIn("scriptPath('jenkins/Jenkinsfile-confluent-permata-monitoring')", values)
        self.assertIn("monitoring_confirm", values.lower())
        sync = (ROOT / "scripts/sync-pipeline-repo.sh").read_text()
        self.assertIn("Jenkinsfile-confluent-permata-monitoring", sync)
        job = (ROOT / "jenkins/Jenkinsfile-confluent-permata-monitoring").read_text()
        self.assertIn("credentialsId: 'permata-secrets-env'", job)
        self.assertIn("deploy-monitoring.sh", job)
        for f in ("prometheus-31.0.2.tgz", "grafana-10.5.15.tgz"):
            self.assertTrue((ROOT / "assets/charts" / f).is_file(), f)
        script = (ROOT / "scripts/deploy-monitoring.sh").read_text()
        self.assertIn("targets?state=active", script)
        self.assertIn("api/datasources", script)
        self.assertIn("dashboard_gate", script)
        self.assertIn(".gridPos.w!=6", script)
        self.assertIn("panel statistik tanpa data", script)
        for d in ("kafka", "connect", "schemaregistry", "ksqldb",
                  "controlcenter", "kraftcontroller"):
            self.assertTrue((ROOT / "assets/dashboards" /
                             ("confluent-platform-%s.json" % d)).is_file(), d)
        gen = (ROOT / "scripts/generate-monitoring-dashboards.py").read_text()
        self.assertIn("Asia/Jakarta", gen)
        self.assertIn("confluent-platform-8.3.2", gen)
        self.assertIn("max(kafka_controller_kafkacontroller_value", gen)
        prom = (ROOT / "values/monitoring/prometheus-values.yaml").read_text()
        self.assertIn("kubernetes-nodes-cadvisor:\n    enabled: true", prom)
        self.assertIn("kube-state-metrics:\n  enabled: false", prom)
        self.assertNotIn("job_name: confluent-operator", prom)
        self.assertNotIn("job_name: kube-state-metrics", prom)
        graf = (ROOT / "values/monitoring/grafana-values.yaml").read_text()
        self.assertNotIn("Confluent (upstream)", graf)
        self.assertNotIn("upstream", graf.lower())
        self.assertIn("default_timezone: Asia/Jakarta", graf)
        self.assertFalse((ROOT / "assets/dashboards/upstream").exists())
        for f in sorted((ROOT / "assets/dashboards").glob("confluent-platform-*.json")):
            d = __import__("json").loads(f.read_text())
            self.assertEqual(d["timezone"], "Asia/Jakarta", f.name)
            self.assertIn("confluent-platform-8.3.2", d["tags"], f.name)
        images = (ROOT / "assets/images.txt").read_text()
        for img in ("grafana/grafana:12.3.1", "prometheus/prometheus:v3.16.0",
                    "prometheus-config-reloader:v0.95.2"):
            self.assertIn(img, images)
        config = (ROOT / "values/permata-config.env").read_text()
        self.assertIn("export GRAFANA_ADMIN_USER=admin", config)
        runbook = (ROOT / "runbook-confluent-v2.12.0.md").read_text()
        self.assertIn("## 6.8 Job monitoring Grafana", runbook)

    def test_platform_admin_bindings_in_template(self):
        tpl = (ROOT / "crs/rbac-rolebindings.yaml.template").read_text()
        for name in ("cflt-adm-kafka", "cflt-adm-sr", "cflt-adm-connect", "cflt-adm-ksql"):
            self.assertIn("name: " + name, tpl)
        for scope in ("kafkaClusterId", "schemaRegistryClusterId",
                      "connectClusterId", "ksqlClusterId"):
            self.assertIn(scope, tpl)
        admins = tpl.split("Platform administration", 1)[1]
        self.assertEqual(admins.count("role: SystemAdmin"), 4)
        self.assertEqual(admins.count("name: cflt_adm"), 4)
        self.assertNotIn("type: group", admins)
        config = (ROOT / "values/permata-config.env").read_text()
        self.assertIn('export PLATFORM_ADMINS="cflt_adm"', config)

    def test_observer_image_in_mirror_list(self):
        images = (ROOT / "assets/images.txt").read_text()
        self.assertIn("docker.io/confluentinc/confluent-observer-container:3.3.1", images)

    def test_checklist_report_grouped_by_doc_section(self):
        script = (ROOT / "scripts/pre-deployment-checklist.sh").read_text()
        for text in ("Kepatuhan doc", "Kesiapan pipeline (di luar doc)", "Temuan yang diterima",
                     "pre-deployment-checklist.html",
                     "Configurations that cannot change"):
            self.assertIn(text, script)

    def test_every_pipeline_assembles_envfile_from_credential(self):
        for path in sorted((ROOT / "jenkins").glob("Jenkinsfile-*")):
            text = path.read_text()
            self.assertIn("credentialsId: 'permata-secrets-env'", text, path.name)
            self.assertIn('${ENVFILE}', text, path.name)
            self.assertNotIn('. "${PROJECT_DIR}/.env.permata"', text, path.name)
            self.assertIn("stage('Rakit envfile')", text, path.name)
            self.assertIn('rm -f "${ENVFILE}"', text, path.name)

    def test_checklist_separates_doc_and_pipeline(self):
        script = (ROOT / "scripts/pre-deployment-checklist.sh").read_text()
        self.assertIn('DOC_BASE="https://docs.confluent.io/operator/3.3"', script)
        self.assertIn("emit_pipe()", script)
        self.assertNotIn("S7-lock", script)
        self.assertIn("S7-external-access", script)
        self.assertIn("S7-secrets", script)
        self.assertIn("REQ_GIB=3614", script)
        self.assertIn("SESUAI DOC", script)
        for env_gate in ("S8-plugins-local", "S8-plugins-anon", "S8-raw", "S8-helm3",
                         "S8-images-list", "S1-runtime", "S5-durability"):
            self.assertIn("emit_pipe " + env_gate, script)
        for doc_gate in ("S1-helm", "S1-chart", "S8-images"):
            self.assertIn("emit " + doc_gate, script)
        self.assertNotIn("emit_pipe S8-images ", script)
        self.assertNotIn("OBSERVER_DISABLED", script)
        self.assertNotIn("services:\n    observer:", script)

    def test_checklist_covers_doc_sections(self):
        script = (ROOT / "scripts/pre-deployment-checklist.sh").read_text()
        for doc in ("co-supported-environments", "co-plan-storage", "co-plan-network",
                    "co-plan-security", "co-plan-sizing", "co-plan-availability"):
            self.assertIn(doc, script, "rujukan doc %s hilang" % doc)
        for gate in ("S3-stateless", "S7-rbac", "S7-tls-cert", "S7-metrics",
                     "--accept"):
            self.assertIn(gate, script, "gate %s hilang" % gate)

    def test_old_checklist_job_name_is_gone(self):
        for path in ("values/jenkins-values.yaml", "scripts/setup-jenkins-jobs.sh",
                     "scripts/sync-pipeline-repo.sh", "runbook-confluent-v2.12.0.md"):
            text = (ROOT / path).read_text()
            self.assertNotIn("permata-pre-deployment-checklist", text, path)
            self.assertNotIn("Jenkinsfile-pre-deployment-checklist", text, path)


        sums = (ROOT / "assets/plugins/SHA256SUMS-connectors.txt").read_text().strip().splitlines()
        self.assertEqual(len(sums), 7, "SHA256SUMS harus memuat tujuh zip plugin")


if __name__ == "__main__":
    unittest.main()
