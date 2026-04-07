#!/usr/bin/env bash
set -euo pipefail

# Confluent Platform cp-ansible Pre-Deployment Validation
# Run this before deploying to catch common issues early.

PASS=0
FAIL=0
WARN=0

pass() { echo "  [PASS] $1"; ((PASS++)); }
fail() { echo "  [FAIL] $1"; ((FAIL++)); }
warn() { echo "  [WARN] $1"; ((WARN++)); }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

echo "=============================="
echo "cp-ansible Preflight Check"
echo "=============================="
echo ""

# -----------------------------------------------------------
# 1. Ansible installed
# -----------------------------------------------------------
echo "1. Checking Ansible installation..."
if command -v ansible-playbook &>/dev/null; then
    ANSIBLE_VER=$(ansible-playbook --version | head -1)
    pass "ansible-playbook found: $ANSIBLE_VER"
else
    fail "ansible-playbook not found in PATH"
fi

# -----------------------------------------------------------
# 2. Confluent Platform collection installed
# -----------------------------------------------------------
echo "2. Checking confluent.platform collection..."
if ansible-galaxy collection list 2>/dev/null | grep -q "confluent.platform"; then
    CP_VER=$(ansible-galaxy collection list 2>/dev/null | grep "confluent.platform" | awk '{print $2}')
    pass "confluent.platform collection installed: $CP_VER"
else
    fail "confluent.platform collection not installed — run: ansible-galaxy collection install confluent.platform"
fi

# -----------------------------------------------------------
# 3. Inventory file parses
# -----------------------------------------------------------
echo "3. Validating inventory file..."
if ansible-inventory -i "$PROJECT_DIR/hosts.yml" --list &>/dev/null; then
    pass "hosts.yml parses successfully"
else
    fail "hosts.yml failed to parse — run: ansible-inventory -i hosts.yml --list"
fi

# -----------------------------------------------------------
# 4. Required host groups present
# -----------------------------------------------------------
echo "4. Checking required host groups..."
REQUIRED_GROUPS="kafka_controller kafka_broker schema_registry kafka_connect ksql kafka_rest control_center_next_gen"
INVENTORY_JSON=$(ansible-inventory -i "$PROJECT_DIR/hosts.yml" --list 2>/dev/null || echo "{}")
for group in $REQUIRED_GROUPS; do
    if echo "$INVENTORY_JSON" | python3 -c "import sys,json; d=json.load(sys.stdin); sys.exit(0 if '$group' in d else 1)" 2>/dev/null; then
        pass "Host group '$group' found"
    else
        fail "Host group '$group' missing from inventory"
    fi
done

# -----------------------------------------------------------
# 5. CA certificate exists and not expiring within 30 days
# -----------------------------------------------------------
echo "5. Checking CA certificate..."
CA_CERT="$PROJECT_DIR/certs/ca.crt"
if [[ -f "$CA_CERT" ]]; then
    pass "CA certificate found: $CA_CERT"
    if openssl x509 -checkend 2592000 -noout -in "$CA_CERT" 2>/dev/null; then
        pass "CA certificate valid for at least 30 days"
    else
        EXPIRY=$(openssl x509 -enddate -noout -in "$CA_CERT" 2>/dev/null | cut -d= -f2)
        fail "CA certificate expiring within 30 days (expires: $EXPIRY)"
    fi
else
    fail "CA certificate not found at $CA_CERT"
fi

# -----------------------------------------------------------
# 6. Per-host TLS certs and keys
# -----------------------------------------------------------
echo "6. Checking per-host TLS certificates..."
HOSTS=$(ansible-inventory -i "$PROJECT_DIR/hosts.yml" --list 2>/dev/null | python3 -c "
import sys, json
data = json.load(sys.stdin)
hosts = data.get('_meta', {}).get('hostvars', {}).keys()
for h in hosts:
    print(h)
" 2>/dev/null || true)

for host in $HOSTS; do
    CERT="$PROJECT_DIR/certs/${host}.crt"
    KEY="$PROJECT_DIR/certs/${host}.key"
    if [[ -f "$CERT" ]]; then
        pass "Certificate found: ${host}.crt"
    else
        fail "Certificate missing: $CERT"
    fi
    if [[ -f "$KEY" ]]; then
        pass "Key found: ${host}.key"
    else
        fail "Key missing: $KEY"
    fi
done

# -----------------------------------------------------------
# 7. Keytab files present
# -----------------------------------------------------------
echo "7. Checking keytab files..."
KEYTAB_PREFIXES="controller broker schemaregistry connect ksql rest controlcenter"
for prefix in $KEYTAB_PREFIXES; do
    FOUND=$(find "$PROJECT_DIR/keytabs" -name "${prefix}_*.keytab" 2>/dev/null | wc -l | tr -d ' ')
    if [[ "$FOUND" -gt 0 ]]; then
        pass "Keytab(s) found for prefix '$prefix' ($FOUND file(s))"
    else
        fail "No keytab files matching '${prefix}_*.keytab' in keytabs/"
    fi
done

# -----------------------------------------------------------
# 8. SSH connectivity
# -----------------------------------------------------------
echo "8. Testing SSH connectivity..."
if ansible all -i "$PROJECT_DIR/hosts.yml" -m ping --one-line 2>/dev/null | grep -q "SUCCESS"; then
    pass "SSH connectivity verified (at least one host reachable)"
else
    warn "SSH connectivity test failed — hosts may be unreachable (expected if running preflight before VM provisioning)"
fi

# -----------------------------------------------------------
# 9. LDAP server reachable
# -----------------------------------------------------------
echo "9. Checking LDAP server reachability..."
LDAP_URL=$(grep -oP 'ldap\.java\.naming\.provider\.url:\s*"\K[^"]+' "$PROJECT_DIR/group_vars/kafka_broker.yml" 2>/dev/null || echo "")
if [[ -n "$LDAP_URL" ]]; then
    LDAP_HOST=$(echo "$LDAP_URL" | sed -E 's|ldaps?://||' | cut -d: -f1)
    LDAP_PORT=$(echo "$LDAP_URL" | sed -E 's|ldaps?://||' | cut -d: -f2)
    LDAP_PORT=${LDAP_PORT:-636}
    if timeout 5 bash -c "echo > /dev/tcp/$LDAP_HOST/$LDAP_PORT" 2>/dev/null; then
        pass "LDAP server reachable at $LDAP_HOST:$LDAP_PORT"
    else
        warn "LDAP server unreachable at $LDAP_HOST:$LDAP_PORT (expected if running preflight outside target network)"
    fi
else
    fail "Could not extract LDAP URL from group_vars/kafka_broker.yml"
fi

# -----------------------------------------------------------
# 10. No REPLACE_ME placeholders remaining
# -----------------------------------------------------------
echo "10. Checking for REPLACE_ME placeholders..."
PLACEHOLDERS=$(grep -rn "REPLACE_ME" "$PROJECT_DIR/group_vars/" 2>/dev/null | wc -l | tr -d ' ')
if [[ "$PLACEHOLDERS" -eq 0 ]]; then
    pass "No REPLACE_ME placeholders found"
else
    warn "$PLACEHOLDERS REPLACE_ME placeholder(s) found in group_vars/ — replace with vault-encrypted values before production deploy"
    grep -rn "REPLACE_ME" "$PROJECT_DIR/group_vars/" 2>/dev/null | while read -r line; do
        echo "         $line"
    done
fi

# -----------------------------------------------------------
# Summary
# -----------------------------------------------------------
echo ""
echo "=============================="
echo "Preflight Summary"
echo "=============================="
echo "  Passed:   $PASS"
echo "  Failed:   $FAIL"
echo "  Warnings: $WARN"
echo ""

if [[ "$FAIL" -gt 0 ]]; then
    echo "RESULT: FAILED — resolve failures before deploying."
    exit 1
else
    echo "RESULT: READY (review any warnings above)"
    exit 0
fi
