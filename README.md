# Confluent Platform 8.1.0 — cp-ansible Deployment (FSI)

Enterprise-grade Confluent Platform deployment using cp-ansible with KRaft mode, layered security (mTLS + Kerberos + OAuth + RBAC), and all major components including Control Center Next-Gen.

## Architecture

```mermaid
graph TB
    subgraph "Security Layers"
        L1["Layer 1: mTLS<br/>Transport encryption + cert identity"]
        L2["Layer 2: Kerberos (SASL/GSSAPI)<br/>Principal-based authentication"]
        L3["Layer 3: OAuth (OAUTHBEARER)<br/>Token-based inter-component auth<br/>(auto-configured by RBAC)"]
        L4["Layer 4: RBAC via MDS + LDAP<br/>Role-based access control"]
        L1 --> L2 --> L3 --> L4
    end

    subgraph "KRaft Cluster"
        C1[Controller 01<br/>ID: 1]
        C2[Controller 02<br/>ID: 2]
        C3[Controller 03<br/>ID: 3]
    end

    subgraph "Broker Cluster"
        B1[Broker 01<br/>ID: 101]
        B2[Broker 02<br/>ID: 102]
        B3[Broker 03<br/>ID: 103]
        MDS[MDS + LDAP]
        B1 --- MDS
    end

    subgraph "Components"
        SR[Schema Registry]
        KC[Kafka Connect]
        KS[ksqlDB]
        RP[REST Proxy]
        C3NG[Control Center<br/>Next-Gen]
    end

    C1 <--> B1
    C2 <--> B2
    C3 <--> B3
    SR --> B1
    KC --> B1
    KS --> B1
    RP --> B1
    C3NG --> B1
```

## Prerequisites

Before deploying, ensure the following are in place:

| Prerequisite | Details |
|---|---|
| **KDC** | MIT Kerberos KDC running with principals for all components |
| **Keytabs** | Extracted to `keytabs/` on the Ansible control node |
| **LDAP** | Directory with service accounts for each component |
| **TLS PKI** | CA cert + per-host certs with FQDN in SAN |
| **Target VMs** | SSH access, sudo, RHEL 8+ or Ubuntu 18.04+ |
| **Ansible** | `ansible-galaxy collection install confluent.platform` |
| **Confluent CLI** | Installed on control node (for post-deploy RBAC setup) |
| **Python 3** | On control node and all target hosts |

### Per-Component Security Requirements

| Component | Certificate | Keytab | LDAP Account |
|---|---|---|---|
| Controller | `controller0X.crt/key` | `controller_controller0X.keytab` | — |
| Broker | `broker0X.crt/key` | `broker_broker0X.keytab` | — |
| Schema Registry | `schema01.crt/key` | `schemaregistry_schema01.keytab` | `schema_registry` |
| Kafka Connect | `connect01.crt/key` | `connect_connect01.keytab` | `connect_worker` |
| ksqlDB | `ksql01.crt/key` | `ksql_ksql01.keytab` | `ksql` |
| REST Proxy | `rest01.crt/key` | `rest_rest01.keytab` | `rest_proxy` |
| C3 Next-Gen | `c3ng01.crt/key` | `controlcenter_c3ng01.keytab` | `control_center` |

## Deployment

### 1. Install the cp-ansible collection

```bash
ansible-galaxy collection install confluent.platform
```

### 2. Configure secrets

Replace all `REPLACE_ME_VAULT_ENCRYPT` values in `group_vars/` with actual credentials:

```bash
# Encrypt each sensitive value
ansible-vault encrypt_string 'actual_password' --name 'mds_super_user_password'

# Or encrypt entire files
ansible-vault encrypt group_vars/kafka_broker.yml
```

### 3. Place certificates and keytabs

```bash
# Copy CA cert and per-host certs
cp /path/to/ca.crt certs/
cp /path/to/controller01.{crt,key} certs/
# ... repeat for all hosts

# Copy keytabs
cp /path/to/controller_controller01.keytab keytabs/
# ... repeat for all components
```

### 4. Run preflight checks

```bash
chmod +x scripts/preflight.sh
./scripts/preflight.sh
```

### 5. Deploy

```bash
ansible-playbook -i hosts.yml confluent.platform.all
```

If using vault-encrypted files:

```bash
ansible-playbook -i hosts.yml confluent.platform.all --ask-vault-pass
```

### 6. Create RBAC role bindings

After deployment completes and MDS is healthy:

```bash
# Update KAFKA_CLUSTER_ID in the script first:
confluent cluster describe  # Get the cluster ID

# Edit scripts/create-role-bindings.sh with the cluster ID, then:
chmod +x scripts/create-role-bindings.sh
./scripts/create-role-bindings.sh
```

### 7. Verify

```bash
# Controller quorum
kafka-metadata.sh --snapshot /var/lib/kafka-controller/__cluster_metadata-0/

# Broker connectivity
kafka-broker-api-versions.sh \
    --bootstrap-server broker01:9093 \
    --command-config client.properties

# Schema Registry
curl -k --cert client.crt --key client.key https://schema01:8081/subjects

# Control Center
# Browser: https://c3ng01:9021

# RBAC bindings
confluent iam rbac role-binding list \
    --kafka-cluster <cluster-id> \
    --principal User:schema_registry
```

## Component Endpoints

| Component | Port | Protocol | URL |
|---|---|---|---|
| Controller | 9093 | mTLS + GSSAPI | `controller01:9093` |
| Broker (external) | 9093 | mTLS + GSSAPI | `broker01:9093` |
| Broker (internal/OAuth) | 9094 | mTLS + OAUTHBEARER | `broker01:9094` |
| MDS | 8090 | HTTPS | `https://broker01:8090` |
| Schema Registry | 8081 | HTTPS | `https://schema01:8081` |
| Kafka Connect | 8083 | HTTPS | `https://connect01:8083` |
| ksqlDB | 8088 | HTTPS | `https://ksql01:8088` |
| REST Proxy | 8082 | HTTPS | `https://rest01:8082` |
| Control Center | 9021 | HTTPS | `https://c3ng01:9021` |

## File Structure

```
fsi-kafka-ansible/
├── .gitignore
├── ansible.cfg
├── hosts.yml                          # Host definitions (IPs, IDs)
├── group_vars/
│   ├── all.yml                        # TLS, Kerberos, RBAC globals
│   ├── kafka_controller.yml           # KRaft controller config
│   ├── kafka_broker.yml               # Broker + MDS LDAP connection
│   ├── schema_registry.yml
│   ├── kafka_connect.yml
│   ├── ksql.yml
│   ├── kafka_rest.yml
│   └── control_center_next_gen.yml    # Must match host group name
├── host_vars/                         # Per-host overrides (if needed)
├── certs/                             # TLS certs (gitignored)
├── keytabs/                           # Kerberos keytabs (gitignored)
├── scripts/
│   ├── preflight.sh                   # Pre-deploy validation
│   └── create-role-bindings.sh        # Post-deploy RBAC setup
└── README.md
```

## Troubleshooting

### Kerberos authentication failures

```bash
# Verify keytab is valid
klist -kt /path/to/keytab

# Test kinit with keytab
kinit -kt /path/to/broker_broker01.keytab kafka/broker01@EXAMPLE.COM
```

### TLS handshake errors

```bash
# Verify cert chain
openssl verify -CAfile certs/ca.crt certs/broker01.crt

# Check cert SAN includes the FQDN
openssl x509 -in certs/broker01.crt -noout -ext subjectAltName

# Test TLS connectivity
openssl s_client -connect broker01:9093 -CAfile certs/ca.crt
```

### MDS / RBAC issues

```bash
# Check MDS health
curl -k https://broker01:8090/security/1.0/authenticate \
    -u mds:password

# Check LDAP connectivity from broker
ldapsearch -H ldaps://ldap.example.com:636 \
    -D "cn=mds_bind,ou=serviceaccounts,dc=example,dc=com" \
    -w password \
    -b "ou=users,dc=example,dc=com" "(uid=schema_registry)"
```

### Control Center not loading

- Verify host group is `control_center_next_gen` (not `control_center`)
- Verify group_vars file is `control_center_next_gen.yml`
- Ensure C3-NG host does NOT share a host with a controller (port 9093 conflict)
- Check `confluent-control-center-next-gen` service status on the C3 node

### Inventory validation

```bash
# Verify inventory parses correctly
ansible-inventory -i hosts.yml --list

# Check a specific group
ansible-inventory -i hosts.yml --graph kafka_broker
```
