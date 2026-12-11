#!/usr/bin/env python3
"""Test untuk fix Kafka JAAS blocker: user_* di plain-jaas.conf + metricReporter disabled."""
from pathlib import Path
import re
import subprocess
import unittest
import yaml


ROOT = Path(__file__).resolve().parents[1]


class KafkaJaasFixTests(unittest.TestCase):
    """TDD untuk blocker Kafka broker CrashLoopBackOff (SASL/PLAIN inter-broker auth)."""

    def test_plain_jaas_conf_includes_user_for_inter_broker_auth(self):
        """Secret credential-plain wajib punya user_<username> untuk inter-broker auth.
        
        Root cause: DynamicLoginManager parse ${file:...} gagal, tapi bahkan setelah
        parse fix, inter-broker auth tetap gagal tanpa user_* entry di plain-jaas.conf.
        
        Referensi: GitHub confluentinc/confluent-kubernetes-examples/security/kraft_sasl_ldap
        contoh resmi: user_kafka="kafka-secret"
        """
        script = (ROOT / "scripts/create-secrets.sh").read_text()
        # Ambil baris plain-jaas.conf dari script
        jaas_line = [l for l in script.splitlines() if "plain-jaas.conf=" in l][0]
        
        # Wajib memuat user_${KAFKA_USER}="${KAFKA_PASS}"
        self.assertIn('user_', jaas_line,
                      "plain-jaas.conf wajib memuat user_<username> entry untuk inter-broker validation")
        self.assertRegex(jaas_line, r'user_\$\{KAFKA_USER\}=.*\$\{KAFKA_PASS\}',
                         "plain-jaas.conf format: user_${KAFKA_USER}=\"${KAFKA_PASS}\"")

    def test_kafka_metric_reporter_disabled(self):
        """Kafka CR wajib disable metricReporter untuk skip confluent.metrics.reporter blocker.
        
        Root cause: generated config punya confluent.metrics.reporter.sasl.jaas.config=${file::...}
        (path kosong) yang akan crash setelah replication listener parse fix.
        
        Referensi: GitHub example kraft_sasl_ldap memakai metricReporter.enabled: false
        """
        template = (ROOT / "crs/kafka-kraft.yaml.template").read_text()
        docs = list(yaml.safe_load_all(template))
        kafka_doc = [d for d in docs if d.get("kind") == "Kafka"][0]
        
        self.assertIn("metricReporter", kafka_doc["spec"],
                      "Kafka CR wajib punya spec.metricReporter")
        self.assertFalse(kafka_doc["spec"]["metricReporter"]["enabled"],
                         "metricReporter.enabled wajib false untuk skip path-kosong blocker")

    def test_kafka_controller_override_exists(self):
        """Kafka CR wajib punya controller listener override (workaround CFK bug).
        
        Referensi: GitHub example kraft_sasl_ldap comment:
        'This is a workaround for an internal CFK bug "Kafka cluster with Kraft mode
        in CFK configures the controller listener with FileLoginModule"'
        
        Revisi 2026-11-04: override menunjuk ${file:/mnt/secrets/credential-plain/
        plain-jaas.conf:sasl.jaas.config} - ekstraksi saat runtime menghasilkan
        JAAS literal yang sama; path secret ada di pod broker. Bukti live:
        Kafka 3/3 RUNNING, inter-broker + controller auth lulus.
        """
        template = (ROOT / "crs/kafka-kraft.yaml.template").read_text()
        docs = list(yaml.safe_load_all(template))
        kafka_doc = [d for d in docs if d.get("kind") == "Kafka"][0]
        
        overrides = kafka_doc["spec"].get("configOverrides", {}).get("server", [])
        controller_override = [o for o in overrides if "listener.name.controller.plain.sasl.jaas.config" in o]
        
        self.assertTrue(controller_override,
                        "Kafka CR wajib punya controller listener override via configOverrides.server")
        self.assertIn("/mnt/secrets/credential-plain/plain-jaas.conf", controller_override[0],
                      "controller override wajib menunjuk plain-jaas.conf credential-plain")
        self.assertIn("sasl.jaas.config", controller_override[0],
                      "controller override wajib mengekstrak key sasl.jaas.config")

    def test_superusers_only_service_principals(self):
        """superUsers hanya principal service account. Principal CN sertifikat
        (kafka.<domain>, kraftcontroller.<domain>) tidak lagi admin."""
        template = (ROOT / "crs/kafka-kraft.yaml.template").read_text()
        docs = list(yaml.safe_load_all(template))
        for kind in ("KRaftController", "Kafka"):
            doc = [d for d in docs if d.get("kind") == kind][0]
            su = doc["spec"]["authorization"]["superUsers"]
            self.assertEqual(su, ["User:${MDS_ADMIN_USER}", "User:${KAFKA_USER}"],
                             f"{kind} superUsers harus dua service principal")
            for principal in su:
                self.assertNotIn(".${DOMAIN}", principal,
                                 f"{kind} superUsers tidak boleh principal CN")

    def test_kafka_uses_jaas_config_for_plain_listeners(self):
        """Semua listener SASL/PLAIN wajib jaasConfig (secretRef credential-plain),
        BUKAN jaasConfigPassThrough.
        
        Revisi 2026-11-04 (menggantikan aturan passThrough): CFK kafka-go menolak
        jaasConfigPassThrough ('jassPassthrough not supported currently for kafka-go')
        dan validasi operator menolak campuran jaasConfig + jaasConfigPassThrough.
        Internal/external/replikation disamakan ke plain + jaasConfig.
        Bukti live: Kafka RUNNING 3/3, produce/consume SASL_SSL:9071 lulus.
        """
        template = (ROOT / "crs/kafka-kraft.yaml.template").read_text()
        docs = list(yaml.safe_load_all(template))
        kafka_doc = [d for d in docs if d.get("kind") == "Kafka"][0]
        
        self.assertNotIn("jaasConfigPassThrough", template,
                         "passThrough tidak didukung kafka-go - tidak boleh muncul di template")
        for listener in ("internal", "external", "replication"):
            conf = kafka_doc["spec"]["listeners"][listener]["authentication"]
            self.assertEqual(conf["type"], "plain", f"listener {listener} wajib plain")
            self.assertIn("jaasConfig", conf, f"listener {listener} wajib jaasConfig")
            self.assertEqual(conf["jaasConfig"]["secretRef"], "credential-plain",
                             f"listener {listener} wajib secretRef credential-plain")

    def test_rendered_cr_has_metric_reporter_disabled(self):
        """Rendered CR (post generate-crs.sh) wajib punya metricReporter.enabled: false."""
        # Regenerate CR dulu
        subprocess.run(
            ["bash", str(ROOT / "scripts/generate-crs.sh")],
            capture_output=True, text=True, cwd=str(ROOT), check=True
        )
        
        rendered = (ROOT / "crs/kafka-kraft.yaml").read_text()
        docs = list(yaml.safe_load_all(rendered))
        kafka_doc = [d for d in docs if d.get("kind") == "Kafka"][0]
        
        self.assertFalse(kafka_doc["spec"]["metricReporter"]["enabled"],
                         "Rendered Kafka CR wajib metricReporter.enabled: false")


if __name__ == "__main__":
    unittest.main()
