# Skill Usage Guide - Confluent Permata

## Overview

Project `confluent-permata` memiliki skill khusus yang enforce compliance dengan `RULES.md`, runbook standards, dan best practices Confluent.

**Skill file:** `/home/cflt_adm/.agents/skills/skill-confluent-permata.md`
**Version:** Check dengan `grep ^version: /home/cflt_adm/.agents/skills/skill-confluent-permata.md`

---

## How It Works

### Auto-Load Triggers
Skill otomatis load saat:
- Working in `/home/cflt_adm/projects/confluent-permata/`
- Mention "permata", "confluent-permata", "CFK", "Kafka" in context
- Before any file edit in project

### What Skill Enforces
1. **RULES.md compliance** - No hardcoded secrets, TLS uses secretRef, JAAS passthrough
2. **Runbook version control** - Only ONE active semver runbook
3. **Backup discipline** - Central backup at `/home/cflt_adm/backups/confluent-permata/`
4. **Doc verification** - Reference official Confluent docs (CFK 3.3) + GitHub examples
5. **Test suite** - All 104 tests must pass

---

## Workflow

### Before Starting Work
```bash
# 1. Skill auto-loads, but you can manually verify:
cd /home/cflt_adm/projects/confluent-permata
ls runbook-confluent-v*.md          # Check active runbook
source .env.permata && echo $CP_VERSION $CFK_VERSION
kubectl get kafka,kraftcontroller -n confluent-permata  # If cluster exists
```

### During Work
- **Hook blocks bad edits automatically:**
  - Hardcoded passwords in CR templates → BLOCK (exit 1)
  - Multiple active runbooks → BLOCK (exit 1)
  - tls.enabled without secretRef → WARN (exit 2)
  - Backup files in project → WARN (exit 2)

- **Emergency bypass (use sparingly):**
  ```bash
  export SKIP_PERMATA_HOOK=1
  # do your edit
  unset SKIP_PERMATA_HOOK
  ```

### Before Claiming Done
```bash
# Run full compliance check
/verify-permata

# Or manually:
cd /home/cflt_adm/projects/confluent-permata
# Check 1: No hardcoded secrets
grep -rn 'password="' crs/*.yaml | grep -v '\${'

# Check 2: ONE runbook
ls runbook-confluent-v*.md | wc -l

# Check 3: TLS secretRef
grep -rn 'tls:' crs/*.yaml.template | grep -A2 'enabled: true' | grep -v secretRef

# Check 4: Tests pass
python3 -m unittest tests.test_fresh_install_regressions tests.test_kafka_jaas_fix
```

---

## Updating Skill After Fixing Issue

**MANDATORY:** Every fix must update the skill.

### Steps:
1. Fix the issue
2. Verify fix works (tests pass, dry-run passes)
3. Edit `/home/cflt_adm/.agents/skills/skill-confluent-permata.md`:
   - Add entry to "Known Issues & Fixes" section
   - Update "Common Violations" table if new violation pattern
   - Increment version at top (PATCH for fixes)
4. Commit with message: `fix(permata): {issue} + update skill v{X.Y.Z}`

### Example Skill Update:
```markdown
### Issue: New violation pattern discovered (2026-11-03)
**Cause:** Agent wrote inline cert in CR instead of secretRef
**Fix:** Changed to `tls.secretRef: tls-new-component`, added cert to create-certs.sh
**Prevention:** Hook now checks all CR templates for tls.enabled without secretRef
```

```markdown
## Changelog
### v1.0.1 (2026-11-03)
- Added: New violation pattern for inline certs
- Fixed: Hook now catches tls.enabled without secretRef in all templates
```

---

## Hook Reference

### Pre-Edit Hook (`pre-edit-permata.sh`)
**Triggers:** Before any file edit in project  
**Checks:**
1. RULES.md exists
2. Only ONE active runbook
3. No hardcoded secrets in `.yaml.template` files
4. TLS uses secretRef (warn)
5. No backup files in project (warn)

**Exit codes:**
- `0` = Pass
- `1` = Block (hard fail - fix required)
- `2` = Warn (soft fail - continue allowed)

**Logs:** `/home/cflt_adm/.agents/logs/hook-permata.log`

### Post-Commit Hook (`post-commit-permata.sh`)
**Triggers:** After git commit if project files changed  
**Checks:**
1. Warn if project changed but skill NOT updated
2. Block if skill changed but version NOT incremented

---

## Compliance Verification Command

### `/verify-permata`
Runs complete compliance check:
- Runbook version uniqueness + semver
- Secret compliance (templates + generated CRs)
- TLS structure (secretRef)
- Backup folder organization
- CR template completeness
- Test suite (104 tests)
- RULES.md key requirements (# ekspektasi, BEFORE/ACTION/AFTER)

**Output:**
```
SUMMARY: PASS=X FAIL=Y WARN=Z
```
- FAIL > 0 → Exit 1 (block)
- WARN > 0 → Exit 0 (pass with warnings)
- All PASS → Exit 0 (full compliance)

---

## Backup Policy

### Central Backup Location
`/home/cflt_adm/backups/confluent-permata/`

### Before Major Changes
```bash
# Backup current runbook
cp runbook-confluent-v*.md /home/cflt_adm/backups/confluent-permata/runbooks/runbook-$(date +%Y%m%d-%H%M%S).md

# Backup CR templates before major change
cp crs/kafka-kraft.yaml.template /home/cflt_adm/backups/confluent-permata/crs/kafka-kraft.yaml.template-$(date +%Y%m%d-%H%M%S)
```

### Cleanup Old Backups (Manual)
```bash
# Compress 30-90 days
find /home/cflt_adm/backups/confluent-permata -name "*.md" -mtime +30 -mtime -90 -exec gzip {} \;

# Delete > 90 days
find /home/cflt_adm/backups/confluent-permata -name "*.gz" -mtime +90 -delete
```

---

## Documentation References

Always verify against these sources:

### Official Confluent Docs (CFK 3.3)
- Overview: https://docs.confluent.io/operator/3.3/overview.html
- Deploy Kafka: https://docs.confluent.io/operator/3.3/co-deploy-kafka.html
- KRaft: https://docs.confluent.io/operator/3.3/co-kraft.html
- RBAC: https://docs.confluent.io/operator/3.3/co-rbac.html
- Storage: https://docs.confluent.io/operator/3.3/co-storage.html
- Security: https://docs.confluent.io/operator/3.3/co-authenticate-kafka.html
- MDS: https://docs.confluent.io/operator/3.3/co-mds.html

### GitHub Examples (kraft_sasl_ldap)
- Security: https://github.com/confluentinc/confluent-kubernetes-examples/tree/master/security
- KRaft SASL LDAP: https://github.com/confluentinc/confluent-kubernetes-examples/tree/master/security/kraft_sasl_ldap
- Credentials: https://github.com/confluentinc/confluent-kubernetes-examples/blob/master/security/kraft_sasl_ldap/creds-kafka-sasl-users.conf

### Project Decisions (from conversation history)
- Listener: internal/external/replication = `plain` SASL/PLAIN dengan `jaasConfig: credential-plain` (lihat runbook 5.2)
- KRaft controller: plain dengan jaasConfig: credential
- RBAC: 4 komponen memakai authorization.type=rbac + binding cluster-scope (runbook 5.4)
- KafkaRestClass: `default` menunjuk REST MDS di broker :8090 (runbook 5.3)
- Komponen SR/Connect/ksqlDB: mTLS inbound `sslClientAuthentication: required`, akses lewat Service internal (runbook 5.6)
- Pipeline: DEPLOY_CONFIRM=APPLY gate for mutations
- Anti-affinity: app=<resource-name>

---

## Troubleshooting

### Hook blocking valid edit?
```bash
# Check what triggered it
cat /home/cflt_adm/.agents/logs/hook-permata.log | tail -20

# Emergency bypass
export SKIP_PERMATA_HOOK=1
# make edit
unset SKIP_PERMATA_HOOK
```

### Skill not loading?
```bash
# Verify skill exists
ls /home/cflt_adm/.agents/skills/skill-confluent-permata.md

# Check triggers match
grep triggers /home/cflt_adm/.agents/skills/skill-confluent-permata.md
```

### Tests failing after fix?
```bash
# Run specific failing test
python3 -m unittest tests.test_fresh_install_regressions.FreshInstallRegressionTests.test_name -v

# Check runbook references updated
grep -n "v1.4.0\|v1.5.0" tests/test_fresh_install_regressions.py
```

### Compliance check fails?
```bash
# Run with verbose
/verify-permata 2>&1 | grep -E "PASS|FAIL|WARN"

# Fix each FAIL, re-run until clean
```

---

## Quick Commands

| Action | Command |
|--------|---------|
| Full compliance check | `/verify-permata` |
| View hook logs | `cat /home/cflt_adm/.agents/logs/hook-permata.log` |
| Check skill version | `grep ^version: /home/cflt_adm/.agents/skills/skill-confluent-permata.md` |
| Backup current runbook | `cp runbook-confluent-v*.md /home/cflt_adm/backups/confluent-permata/runbooks/runbook-$(date +%Y%m%d-%H%M%S).md` |
| Run tests | `python3 -m unittest tests.test_fresh_install_regressions tests.test_kafka_jaas_fix` |
| Check live cluster | `kubectl get kafka,kraftcontroller,schemaregistry,connect,ksqldb,controlcenter -n confluent-permata` |
| View RULES.md | `cat /home/cflt_adm/docs/RULES.md` |
