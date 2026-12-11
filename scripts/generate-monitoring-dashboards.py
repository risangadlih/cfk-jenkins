#!/usr/bin/env python3
"""Bangun dashboard operasional per komponen Confluent.

Layout seragam: kartu statistik w=6 h=4 empat per baris, timeseries w=12 h=8
dua per baris. Timezone Asia/Jakarta. Agregasi memakai max untuk angka cluster
dan sum untuk angka per broker.
"""
import json
import pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "assets/dashboards"

NS = "confluent-permata"
SEL = f'kubernetes_namespace="{NS}"'
TAGS = ["confluent", "confluent-platform-8.3.2", "cfk-3.3.1"]


def stat(pid, title, expr, unit, x, y):
    return {
        "id": pid, "type": "stat", "title": title, "description": expr,
        "datasource": "Prometheus",
        "gridPos": {"x": x, "y": y, "w": 6, "h": 4},
        "fieldConfig": {"defaults": {"unit": unit}, "overrides": []},
        "options": {"reduceOptions": {"calcs": ["lastNotNull"], "values": False},
                    "colorMode": "value", "graphMode": "area",
                    "textMode": "auto"},
        "targets": [{"refId": "A", "expr": expr}],
    }


def ts(pid, title, targets, unit, x, y):
    return {
        "id": pid, "type": "timeseries", "title": title,
        "description": " | ".join(e for e, _ in targets),
        "datasource": "Prometheus",
        "gridPos": {"x": x, "y": y, "w": 12, "h": 8},
        "fieldConfig": {"defaults": {
            "unit": unit,
            "custom": {"lineWidth": 2, "fillOpacity": 12,
                       "showPoints": "never", "drawStyle": "line"},
        }, "overrides": []},
        "targets": [{"refId": chr(65 + i), "expr": e, "legendFormat": l}
                    for i, (e, l) in enumerate(targets)],
        "options": {"legend": {"displayMode": "table", "placement": "bottom",
                               "showLegend": True, "calcs": ["mean", "last"]}},
    }


def dashboard(uid, title, desc, tag, panels):
    return {
        "uid": uid, "title": title, "description": desc,
        "tags": TAGS + [tag], "timezone": "Asia/Jakarta",
        "schemaVersion": 41, "version": 1, "editable": False,
        "refresh": "30s", "time": {"from": "now-6h", "to": "now"},
        "templating": {"list": []}, "annotations": {"list": []},
        "panels": panels,
    }


def kafka():
    p = [
        stat(1, "Brokers Online",
             f'count(kafka_server_replicamanager_value{{name="LeaderCount",{SEL}}})', "none", 0, 0),
        stat(2, "Online Partitions",
             f'max(kafka_controller_kafkacontroller_value{{name="GlobalPartitionCount",{SEL}}})', "none", 6, 0),
        stat(3, "Under Min ISR",
             f'sum(kafka_server_replicamanager_value{{name="UnderMinIsrPartitionCount",{SEL}}})', "none", 12, 0),
        stat(4, "Total Topics",
             f'max(kafka_controller_kafkacontroller_value{{name="GlobalTopicCount",{SEL}}})', "none", 18, 0),
        stat(5, "Total Partitions",
             f'max(kafka_controller_kafkacontroller_value{{name="GlobalPartitionCount",{SEL}}})', "none", 0, 4),
        stat(6, "Messages In",
             f'sum(kafka_server_brokertopicmetrics_oneminuterate{{name="MessagesInPerSec",{SEL}}})', "ops", 6, 4),
        stat(7, "Bytes In",
             f'sum(kafka_server_brokertopicmetrics_oneminuterate{{name="BytesInPerSec",{SEL}}})', "Bps", 12, 4),
        stat(8, "Bytes Out",
             f'sum(kafka_server_brokertopicmetrics_oneminuterate{{name="BytesOutPerSec",{SEL}}})', "Bps", 18, 4),
        stat(9, "Log Size",
             f'sum(kafka_log_log_value{{name="Size",app="kafka",{SEL}}})', "bytes", 0, 8),
        stat(10, "Fetch Requests/sec",
             f'sum(kafka_network_requestmetrics_oneminuterate{{request="Fetch",app="kafka",{SEL}}})', "ops", 6, 8),
        stat(11, "Produce Requests/sec",
             f'sum(kafka_network_requestmetrics_oneminuterate{{request="Produce",app="kafka",{SEL}}})', "ops", 12, 8),
        stat(12, "Under Replicated Partitions",
             f'sum(kafka_server_replicamanager_value{{name="UnderReplicatedPartitions",{SEL}}})', "none", 18, 8),
        ts(13, "Throughput per Broker", [
            (f'sum by (pod)(kafka_server_brokertopicmetrics_oneminuterate{{name="BytesInPerSec",{SEL}}})', "{{pod}} in"),
            (f'sum by (pod)(kafka_server_brokertopicmetrics_oneminuterate{{name="BytesOutPerSec",{SEL}}})', "{{pod}} out"),
        ], "Bps", 0, 12),
        ts(14, "Messages In per Broker", [
            (f'sum by (pod)(kafka_server_brokertopicmetrics_oneminuterate{{name="MessagesInPerSec",{SEL}}})', "{{pod}}"),
        ], "ops", 12, 12),
        ts(15, "Requests per Second", [
            (f'sum by (pod)(kafka_network_requestmetrics_oneminuterate{{request="Fetch",app="kafka",{SEL}}})', "{{pod}} fetch"),
            (f'sum by (pod)(kafka_network_requestmetrics_oneminuterate{{request="Produce",app="kafka",{SEL}}})', "{{pod}} produce"),
        ], "ops", 0, 20),
        ts(16, "Request Handler Idle", [
            (f'avg by (pod)(kafka_server_kafkarequesthandlerpool_oneminuterate{{name="RequestHandlerAvgIdlePercent",{SEL}}})', "{{pod}}"),
        ], "percentunit", 12, 20),
        ts(17, "CPU Usage", [
            ('sum by (pod)(rate(container_cpu_usage_seconds_total{pod=~"kafka-.*",container="kafka"}[5m]))', "{{pod}}"),
        ], "short", 0, 28),
        ts(18, "Memory Usage", [
            ('sum by (pod)(container_memory_usage_bytes{pod=~"kafka-.*",container="kafka"})', "{{pod}}"),
        ], "bytes", 12, 28),
        ts(19, "Volume Used", [
            (f'sum(io_confluent_caas_volumemetrics_used{{app="kafka",{SEL}}})', "used"),
        ], "bytes", 0, 36),
        ts(20, "Volume Available", [
            (f'avg(io_confluent_caas_volumemetrics_percentavailable{{app="kafka",{SEL}}})', "available"),
        ], "percentunit", 12, 36),
    ]
    return dashboard("cfk-kafka", "Confluent Platform - Kafka",
                     "Kafka cluster: partitions, throughput, requests, resource.",
                     "cp-server-8.3.2", p)


def kraft():
    p = [
        stat(1, "Fenced Broker Count",
             f'max(kafka_controller_kafkacontroller_value{{name="FencedBrokerCount",{SEL}}})', "none", 0, 0),
        stat(2, "Metadata Error Count",
             f'sum(kafka_controller_kafkacontroller_value{{name="MetadataErrorCount",{SEL}}})', "none", 6, 0),
        stat(3, "Active Leader (node ID)",
             f'max(kafka_server_raft_metrics_current_leader{{{SEL}}})', "none", 12, 0),
        stat(4, "Leader Election Rate",
             f'sum(kafka_controller_controllerstats_oneminuterate{{name="ElectionFromEligibleLeaderReplicasPerSec",{SEL}}})', "ops", 18, 0),
        stat(5, "Active Brokers",
             f'max(kafka_controller_kafkacontroller_value{{name="ActiveBrokerCount",{SEL}}})', "none", 0, 4),
        stat(6, "Global Partitions",
             f'max(kafka_controller_kafkacontroller_value{{name="GlobalPartitionCount",{SEL}}})', "none", 6, 4),
        stat(7, "Metadata Error Rate",
             f'sum(rate(kafka_controller_kafkacontroller_value{{name="MetadataErrorCount",{SEL}}}[5m]))', "ops", 12, 4),
        stat(8, "Applied Record Lag",
             f'max(kafka_controller_kafkacontroller_value{{name="LastAppliedRecordLagMs",{SEL}}})', "ms", 18, 4),
        ts(9, "Committed Record Offset", [
            (f'max by (pod)(kafka_controller_kafkacontroller_value{{name="LastCommittedRecordOffset",{SEL}}})', "{{pod}}"),
        ], "none", 0, 8),
        ts(10, "Applied Record Offset", [
            (f'max by (pod)(kafka_controller_kafkacontroller_value{{name="LastAppliedRecordOffset",{SEL}}})', "{{pod}}"),
        ], "none", 12, 8),
        ts(11, "Metadata Error Rate", [
            (f'sum by (pod)(rate(kafka_controller_kafkacontroller_value{{name="MetadataErrorCount",{SEL}}}[5m]))', "{{pod}}"),
        ], "ops", 0, 16),
        ts(12, "CPU Usage", [
            ('sum by (pod)(rate(container_cpu_usage_seconds_total{pod=~"kraftcontroller-.*",container="kraftcontroller"}[5m]))', "{{pod}}"),
        ], "short", 12, 16),
        ts(13, "Memory Usage", [
            ('sum by (pod)(container_memory_usage_bytes{pod=~"kraftcontroller-.*",container="kraftcontroller"})', "{{pod}}"),
        ], "bytes", 0, 24),
        ts(14, "Leader Election Rate", [
            (f'sum by (pod)(kafka_controller_controllerstats_oneminuterate{{name="ElectionFromEligibleLeaderReplicasPerSec",{SEL}}})', "{{pod}}"),
        ], "ops", 12, 24),
    ]
    return dashboard("cfk-kraftcontroller", "Confluent Platform - KRaft Controller",
                     "KRaft quorum: leader, metadata errors, offsets, resource.",
                     "cp-server-8.3.2", p)


def schemaregistry():
    p = [
        stat(1, "Instance",
             f'count(container_memory_usage_bytes{{container="schemaregistry",namespace="{NS}"}})', "none", 0, 0),
        stat(2, "Schemas Registered",
             "max(kafka_schema_registry_registered_count_registered_count)", "none", 6, 0),
        stat(3, "Schemas Deleted",
             "max(kafka_schema_registry_deleted_count_deleted_count)", "none", 12, 0),
        stat(4, "Schemas Created",
             "sum(kafka_schema_registry_avro_schemas_created_avro_schemas_created)", "none", 18, 0),
        ts(5, "API Success Rate", [
            ("sum(rate(kafka_schema_registry_api_success_count_api_success_count[5m]))", "success"),
        ], "ops", 0, 4),
        ts(6, "Schema Create Rate", [
            ("sum(rate(kafka_schema_registry_avro_schemas_created_avro_schemas_created[5m]))", "created"),
        ], "ops", 12, 4),
        ts(7, "CPU Usage", [
            ('sum by (pod)(rate(container_cpu_usage_seconds_total{pod=~"schemaregistry-.*",container="schemaregistry"}[5m]))', "{{pod}}"),
        ], "short", 0, 12),
        ts(8, "Memory Usage", [
            ('sum by (pod)(container_memory_usage_bytes{pod=~"schemaregistry-.*",container="schemaregistry"})', "{{pod}}"),
        ], "bytes", 12, 12),
    ]
    return dashboard("cfk-schemaregistry", "Confluent Platform - Schema Registry",
                     "Schema Registry: instances, schemas, resource.",
                     "cp-schema-registry-8.3.2", p)


def connect():
    p = [
        stat(1, "Instance",
             f'count(container_memory_usage_bytes{{container="connect",namespace="{NS}"}})', "none", 0, 0),
        stat(2, "Connectors",
             f'sum(kafka_connect_connect_worker_metrics_connector_count{{{SEL}}})', "none", 6, 0),
        stat(3, "Tasks Total",
             f'sum(kafka_connect_connect_worker_metrics_task_count{{{SEL}}})', "none", 12, 0),
        stat(4, "Tasks Running",
             f'sum(kafka_connect_connect_worker_metrics_connector_running_task_count{{{SEL}}})', "none", 18, 0),
        ts(5, "Connectors and Tasks per Worker", [
            (f'sum by (pod)(kafka_connect_connect_worker_metrics_connector_count{{{SEL}}})', "{{pod}} connectors"),
            (f'sum by (pod)(kafka_connect_connect_worker_metrics_task_count{{{SEL}}})', "{{pod}} tasks"),
        ], "none", 0, 4),
        ts(6, "Connector IO", [
            (f'sum by (pod)(kafka_connect_connect_metrics_incoming_byte_rate{{{SEL}}})', "{{pod}} in"),
            (f'sum by (pod)(kafka_connect_connect_metrics_network_io_rate{{{SEL}}})', "{{pod}} net"),
        ], "Bps", 12, 4),
        ts(7, "CPU Usage", [
            ('sum by (pod)(rate(container_cpu_usage_seconds_total{pod=~"connect-.*",container="connect"}[5m]))', "{{pod}}"),
        ], "short", 0, 12),
        ts(8, "Memory Usage", [
            ('sum by (pod)(container_memory_usage_bytes{pod=~"connect-.*",container="connect"})', "{{pod}}"),
        ], "bytes", 12, 12),
    ]
    return dashboard("cfk-connect", "Confluent Platform - Connect",
                     "Connect workers: instances, connectors, tasks, resource.",
                     "cp-server-connect-8.3.2", p)


def ksqldb():
    p = [
        stat(1, "Instance",
             f'count(container_memory_usage_bytes{{container="ksqldb",namespace="{NS}"}})', "none", 0, 0),
        stat(2, "Running Queries",
             "sum(io_confluent_ksql_metrics_confluent_ksql_engine_query_stats_running_queries)", "none", 6, 0),
        stat(3, "Rebalance Queries",
             "sum(io_confluent_ksql_metrics_confluent_ksql_engine_query_stats_rebalancing_queries)", "none", 12, 0),
        stat(4, "Stop Queries",
             "sum(io_confluent_ksql_metrics_confluent_ksql_engine_query_stats_not_running_queries)", "none", 18, 0),
        stat(5, "Queries in Error State",
             "sum(io_confluent_ksql_metrics_confluent_ksql_engine_query_stats_error_queries)", "none", 0, 4),
        stat(6, "Active Queries",
             "sum(io_confluent_ksql_metrics_confluent_ksql_engine_query_stats_num_active_queries)", "none", 6, 4),
        stat(7, "Idle Queries",
             "sum(io_confluent_ksql_metrics_confluent_ksql_engine_query_stats_num_idle_queries)", "none", 12, 4),
        stat(8, "Persistent Queries",
             "sum(io_confluent_ksql_metrics_confluent_ksql_engine_query_stats_num_persistent_queries)", "none", 18, 4),
        ts(9, "Messages Consumed and Produced", [
            ("sum by (pod)(io_confluent_ksql_metrics_confluent_ksql_engine_query_stats_messages_consumed_per_sec)", "{{pod}} consumed"),
            ("sum by (pod)(io_confluent_ksql_metrics_confluent_ksql_engine_query_stats_messages_produced_per_sec)", "{{pod}} produced"),
        ], "ops", 0, 8),
        ts(10, "Bytes Consumed", [
            ("sum by (pod)(rate(io_confluent_ksql_metrics_confluent_ksql_engine_query_stats_bytes_consumed_total[5m]))", "{{pod}}"),
        ], "Bps", 12, 8),
        ts(11, "CPU Usage", [
            ('sum by (pod)(rate(container_cpu_usage_seconds_total{pod=~"ksqldb-.*",container="ksqldb"}[5m]))', "{{pod}}"),
        ], "short", 0, 16),
        ts(12, "Memory Usage", [
            ('sum by (pod)(container_memory_usage_bytes{pod=~"ksqldb-.*",container="ksqldb"})', "{{pod}}"),
        ], "bytes", 12, 16),
    ]
    return dashboard("cfk-ksqldb", "Confluent Platform - ksqlDB",
                     "ksqlDB: instances, query states, throughput, resource.",
                     "cp-ksqldb-server-8.3.2", p)


def controlcenter():
    p = [
        stat(1, "Instance",
             f'count(container_memory_usage_bytes{{container="controlcenter",namespace="{NS}"}})', "none", 0, 0),
        stat(2, "Missing Topic Configurations",
             "max(rest_utils_healthcheck_missing_topic_configurations)", "none", 6, 0),
        stat(3, "CPU Usage",
             'sum(rate(container_cpu_usage_seconds_total{pod=~"controlcenter-.*",container="controlcenter"}[5m]))',
             "short", 12, 0),
        stat(4, "Memory Usage",
             'sum(container_memory_usage_bytes{pod=~"controlcenter-.*",container="controlcenter"})',
             "bytes", 18, 0),
        ts(5, "CPU Usage", [
            ('sum by (pod)(rate(container_cpu_usage_seconds_total{pod=~"controlcenter-.*",container="controlcenter"}[5m]))', "{{pod}}"),
        ], "short", 0, 4),
        ts(6, "Memory Usage", [
            ('sum by (pod)(container_memory_usage_bytes{pod=~"controlcenter-.*",container="controlcenter"})', "{{pod}}"),
        ], "bytes", 12, 4),
    ]
    return dashboard("cfk-controlcenter", "Confluent Platform - Control Center",
                     "Control Center: instance, health, resource.",
                     "cp-enterprise-control-center-next-gen-2.6.1", p)


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    for fn in (kafka, kraft, connect, schemaregistry, ksqldb, controlcenter):
        dash = fn()
        path = OUT / f"confluent-platform-{dash['uid'].replace('cfk-', '')}.json"
        path.write_text(json.dumps(dash, indent=2) + "\n")
        print("wrote", path.name)


if __name__ == "__main__":
    main()
