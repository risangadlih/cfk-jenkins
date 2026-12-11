# Backup Policy - Confluent Permata

## Central Backup Location
`/home/cflt_adm/backups/confluent-permata/`

## Structure
```
backups/confluent-permata/
├── runbooks/      # Old runbook versions
├── teardown/      # Old teardown docs
├── configs/       # Config snapshots (.confluent.env, .env.permata)
├── crs/           # CR template snapshots before major changes
└── logs/          # Hook execution logs
```

## Naming Convention
`{artifact-name}-{YYYYMMDD-HHMMSS}{.ext}`

Examples:
- `runbook-confluent-v1.4.0-20261102.md`
- `teardown-confluent-permata-v1.3.2-20261102.md`
- `.confluent.env-20261007-102849`
- `kafka-kraft.yaml.template-20261103-140000`

## Retention Policy
| Age | Action |
|-----|--------|
| < 30 days | Keep all |
| 30-90 days | Compress to tar.gz |
| > 90 days | Archive to cold storage or delete |

## Backup Triggers
**Automatic (via hooks/scripts):**
- Before creating new runbook version
- Before major CR template change
- Before .env.permata change
- Before teardown doc update

**Manual:**
- `./scripts/backup-permata.sh` (create snapshot)

## Restore Procedure
```bash
# Restore runbook
cp /home/cflt_adm/backups/confluent-permata/runbooks/runbook-confluent-v1.5.0-20261102.md \
   /home/cflt_adm/projects/confluent-permata/runbook-confluent-v1.5.0.md

# Restore config
cp /home/cflt_adm/backups/confluent-permata/configs/.confluent.env-20261009-101553 \
   /home/cflt_adm/.confluent.env
```

## Compliance
- NO backup files in project root or subdirectories (except central backup dir)
- Only ONE active runbook in project: `runbook-confluent-v{MAJOR}.{MINOR}.{PATCH}.md`
- Old versions moved to central backup immediately
- `.gitignore` prevents accidental commit of backups
