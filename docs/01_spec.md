# Technical Specification: Changing the Locks — Migrating Application Trust from Vault OSS to Vault Enterprise

> Implementation status: the operational Vault OSS Phase 1 baseline is documented in
> [02_phase1_oss_baseline.md](./02_phase1_oss_baseline.md), and its connected application is
> documented in [03_phase1_application.md](./03_phase1_application.md). The Enterprise migration
> landing zone and staged cutover contract are documented in
> [04_enterprise_migration.md](./04_enterprise_migration.md). The implemented, operational
> cutover is documented in [05_enterprise_cutover.md](./05_enterprise_cutover.md).
> The implemented reverse migration and no-lock-in proof are documented in
> [06_bidirectional_portability.md](./06_bidirectional_portability.md).
> Static KV-v2 state migration through separate least-privilege identities is documented in
> [07_vault_airlock.md](./07_vault_airlock.md).

## 1. Executive Summary & Overview

### 1.1 Core Metaphor & Thesis
The architectural metaphor is direct and intuitive:
> **"The application stays in the house. Vault changes the locks, replaces the keys, and invalidates the old ones."**

The demonstration validates that modern cloud applications do not need to own, persist, or orchestrate key migrations. Instead, the application consumes secrets and trust dynamically from HashiCorp Vault. When migrating from Vault Open Source (OSS) to a fresh Vault Enterprise (ENT) deployment, all cryptographic and authentication anchors ("locks") are replaced in a live environment without incurring application downtime, dropped transactions, or credential leaks.

### 1.2 The Three Locks
The demo isolates and rotates three core trust primitives:

| Lock Primitive | Vault Subsystem | Migration Challenge | Zero-Downtime Strategy |
| :--- | :--- | :--- | :--- |
| **Lock 1: PKI / TLS** | Vault PKI Secrets Engine | Client trust store and intermediate CA chain validation | Overlapping CA trust, cross-signed intermediates, manual chain overrides, rolling cert refresh |
| **Lock 2: Database Credentials** | Vault Database Secrets Engine | Active connection state and non-migrating lease lifecycles | Dual connection pools, Vault Agent template file-watch, graceful pool drain, lease revocation |
| **Lock 3: Application Data Encryption** | Vault Transit Secrets Engine | Non-exportable keys across independent clusters | Application-level envelope routing (`vault-cluster/key/vN`), new-write / dual-read, memory-only decrypt-and-re-encrypt |

### 1.3 Key Architectural Distinction: Fresh Enterprise vs. In-Place Upgrade
- **In-Place Upgrade (Storage Retained):** Preserves Raft storage, barrier keys, mount paths, leases, and tokens. This demonstrates enterprise binary licensing and feature unlocking, but does not exercise a true cryptographic lock replacement.
- **Fresh Vault Enterprise Cluster (Isolated Trust Boundary):** Stood up as a clean cluster alongside OSS. Leases, tokens, and non-exportable Transit keys do not transfer automatically. This demonstrates absolute trust migration, zero-downtime cutover, and definitive revocation of the legacy trust plane.

### 1.4 Enterprise availability invariant

Vault Enterprise is a permanent, always-available platform in this laboratory. No forward, reverse,
reset, replay, or cleanup workflow may seal, stop, retire, delete, or degrade the Enterprise cluster,
its `app-production/` namespace, engines, keys, or administrative access.

When the application moves back to OSS, only the Goldie Locks Enterprise application client may be
deactivated. This is a local runtime action: its in-memory token is cleared and further application
requests to Enterprise are blocked until the client authenticates again. Vault Enterprise itself
remains healthy, available, and unchanged.

---

## 2. Architecture & System Topologies

### 2.1 Component Topology Diagram

```mermaid
flowchart TB
    subgraph Traffic["Workload & Verification"]
        K6["k6 Continuous Load Generator"]
        GF["Grafana Metrics & Live Telemetry"]
    end

    subgraph AppPlane["Application Runtime Plane"]
        APP["Backend Application Engine"]
        VA["Vault Agent (Sidecar / Process)"]
        CP["Credential Provider (File Watcher & Pool Manager)"]
        MIG["Transit Migration Worker (Ephemeral Dual-Trust)"]
        APP --- VA
        APP --- CP
        APP --- MIG
    end

    subgraph TargetDB["Data Layer"]
        DB[(PostgreSQL / MySQL Database)]
    end

    subgraph VaultOSS["Legacy Cluster: Vault OSS"]
        OSS_PKI["PKI Engine (oss-ca-v1)"]
        OSS_DB["Database Engine (Dynamic v-oss-*)"]
        OSS_TR["Transit Engine (oss-key:v1, Non-Exportable)"]
    end

    subgraph VaultENT["Target Cluster: Vault Enterprise"]
        subgraph NS["Namespace: /app-production"]
            ENT_PKI["PKI Engine (ent-ca-v1 / Cross-Signed)"]
            ENT_DB["Database Engine (Dynamic v-ent-*, Auto-Root-Rotate)"]
            ENT_TR["Transit Engine (ent-key:v1)"]
            ENT_CG["Control Groups & Sentinel Policies"]
            ENT_REP["Performance Replication Ready"]
        end
    end

    K6 -->|HTTP / TLS Traffic| APP
    APP -->|Dynamic Creds & Pool Swaps| DB
    VA -.->|AppRole Auth & Templates| VaultOSS
    VA -.->|AppRole Auth & Templates| VaultENT
    APP -->|Decrypt Legacy Records| OSS_TR
    APP -->|Encrypt New Records| ENT_TR
    MIG -->|Walk & Migrate Ciphertext| DB
    MIG -->|OSS Decrypt -> Memory -> ENT Encrypt| ENT_TR
    MIG -->|OSS Decrypt| OSS_TR
    APP -.->|Metrics Export| GF
    DB -.->|Telemetry| GF
    VaultOSS -.->|Audit / Leases| GF
    VaultENT -.->|Audit / Leases| GF
```

### 2.2 System Components & Responsibilities

1. **Backend Application (`backend-service`):**
   - Implements atomic database connection pool swapping driven by local rendered template updates.
   - Enforces zero plaintext persistence to disk or log streams.
   - Parses application-level ciphertext envelopes for intelligent multi-cluster Transit routing.
2. **Vault Agent Sidecar:**
   - Handles AppRole authentication against both Vault endpoints during transitional phases.
   - Renders dynamic database credentials, CA bundles, and certificates via Consul/Vault templates.
   - Executes atomic atomic signal or file notification when credentials rotate.
3. **Primary Database (PostgreSQL/MySQL):**
   - Configured with dedicated Vault admin roles for dynamic user provisioning and lease drops.
   - Stores user data with Transit-encrypted columns.
4. **Transit Migration Worker:**
   - Ephemeral, restricted process with temporary authorization to read OSS Transit and write Enterprise Transit.
   - Decrypts legacy payload in memory and writes updated enterprise ciphertext envelopes back to the database.
5. **Observability Stack (k6 + Prometheus + Grafana):**
   - High-throughput synthetic user load generating continuous create, read, update transactions.
   - Real-time dashboard capturing p95/p99 latency, error rates, lease counts, connection counts, and migration progress.

---

## 3. Staged 6-Phase Migration Spine

```mermaid
sequenceDiagram
    autonumber
    participant K6 as k6 Generator
    participant App as App + Agent
    participant DB as Target DB
    participant OSS as Vault OSS
    participant ENT as Vault Enterprise

    Note over K6,ENT: Phase 1: Baseline Execution (OSS Active)
    K6->>App: Continuous HTTP Requests (TLS)
    App->>OSS: AppRole Auth & Transit Encrypt
    App->>DB: DB Queries via OSS Lease (v-oss-user)

    Note over K6,ENT: Phase 2: Enterprise Cluster Stood Up
    App->>ENT: Validate AppRole & Namespace Mounts

    Note over K6,ENT: Phase 3: PKI Trust Migration
    App->>ENT: Fetch Cross-Signed Certs (Overlap Trust)
    App->>App: Hot-Reload TLS Certificate Chain

    Note over K6,ENT: Phase 4: Dynamic Database Credential Cutover
    ENT->>DB: Provision Dynamic Identity (v-ent-user)
    App->>ENT: Vault Agent renders v-ent credentials
    App->>DB: Establish new pool (v-ent), Drain old pool (v-oss)
    OSS->>DB: Revoke OSS Lease -> v-oss user dropped
    App->>DB: Test old credential -> Access Denied (Proof)

    Note over K6,ENT: Phase 5: Transit Encryption Migration
    App->>ENT: Encrypt incoming writes (ent-key:v1)
    App->>DB: Write records with 'vault-ent/key/v1' envelope
    loop Background Worker Batch Decrypt-and-Re-encrypt
        App->>DB: Select OSS Ciphertext
        App->>OSS: Decrypt (oss-key:v1) in RAM
        App->>ENT: Encrypt (ent-key:v1)
        App->>DB: Update ciphertext envelope to Enterprise
    end

    Note over K6,ENT: Phase 6: Decommission OSS
    OSS->>OSS: Revoke Tokens, Invalidate Mounts, Seal Cluster
    K6->>App: Traffic remains 100% healthy, 0 errors
```

### Phase 1: Baseline Operation (Vault OSS)
- **State:** Application is registered via AppRole to Vault OSS.
- **PKI:** Serving TLS via `oss-ca-v1` issued certificates.
- **Database:** Vault Agent renders dynamic PostgreSQL user `v-oss-<uuid>` with a 1-hour TTL.
- **Transit:** Customer PII encrypted with `oss-key:v1` (non-exportable).
- **Validation:** k6 load generator runs continuously at steady state (50–100 RPS). Error rate = 0%.

### Phase 2: Staged Enterprise Infrastructure
- **State:** Fresh Vault Enterprise cluster initialized with automated license provisioning and auto-unseal (AWS KMS / Azure Key Vault / GCP KMS / Transit unseal).
- **Enterprise Features Enabled:**
  - Application dedicated namespace (`/app-production`).
  - Namespace-scoped AppRole, PKI, Database, and Transit engines.
  - Audit logging to secure destination.
- **Validation:** Application verifies network connectivity and AppRole credentials against Enterprise without routing operational traffic.

### Phase 3: Lock 1 — PKI & TLS Migration
- **Mechanism:**
  - Enterprise Root CA or Intermediate CA established.
  - Cross-signed intermediate certificates generated to enable mutual validation between the old and new trust chains.
  - Client trust stores updated with the Enterprise CA bundle.
  - Vault Agent template renders new certificate bundle with `manual_chain` override.
  - Application reloads TLS listener without process restart.
- **Verification:** Continuous HTTPS transactions continue with zero TLS handshake errors or client disconnects.

### Phase 4: Lock 2 — Dynamic Database Credentials Cutover
- **Mechanism:**
  - Vault Enterprise Database Secrets Engine configured with automated root rotation and connection templates.
  - Vault Agent switches template query to Enterprise mount, rendering dynamic user `v-ent-<uuid>`.
  - Application credential provider notices file modification, initializes secondary connection pool with `v-ent-*`, marks it primary, and initiates graceful drain of the `v-oss-*` pool.
  - OSS dynamic leases reach expiration or are explicitly revoked via `vault lease revoke -prefix database/creds/`.
- **The Proof Moment:**
  - Attempting explicit database connection with the revoked `v-oss-*` credentials returns `FATAL: role "v-oss-..." does not exist` or `password authentication failed`.
  - Application database traffic remains 100% uninterrupted on `v-ent-*`.

### Phase 5: Lock 3 — Transit Encryption Migration (The Locked-Room Challenge)
- **Mechanism:**
  - *Constraint:* OSS Transit key was intentionally generated as non-exportable; keys cannot be exported via API.
  - *Write Strategy:* Application immediately routes all new write encryptions to Enterprise Transit (`ent-key:v1`).
  - *Read Strategy (Dual-Read Routing):* Application inspects ciphertext envelope prefix:
    - If `vault-oss/customer-data/...` -> route decryption to Vault OSS.
    - If `vault-ent/customer-data/...` -> route decryption to Vault Enterprise.
  - *Background Migration Process:* Ephemeral worker iterates over database rows containing `vault-oss` prefixes:
    1. Read encrypted row.
    2. Decrypt in-memory via Vault OSS Transit endpoint.
    3. Re-encrypt in-memory via Vault Enterprise Transit endpoint.
    4. Write updated ciphertext envelope (`vault-ent/...`) back to database.
    5. Plaintext is never written to disk, swap, or log files.
- **Verification:** Grafana gauge tracks legacy OSS ciphertexts decrementing to exactly 0.

### Phase 6: Decommissioning & Retirement of Vault OSS
- **Mechanism:**
  - Revoke all remaining OSS tokens and lease prefixes.
  - Seal Vault OSS cluster (`vault operator seal`).
  - Terminate OSS daemon / container.
- **Verification:**
  - k6 load test logs 0 dropped requests across the entire cutover.
  - Enterprise audit logs demonstrate complete governance capture under the dedicated namespace.

---

## 4. Technical Architecture Details & Corrections

### 4.1 Application-Level Ciphertext Envelope Specification
To eliminate ambiguity when managing multiple Transit keys and clusters, ciphertext must never rely solely on Vault's standard `vault:v1:` prefix.

#### Structured JSON Envelope
```json
{
  "provider": "vault-transit",
  "cluster": "vault-ent",
  "namespace": "app-production",
  "key_name": "customer-pii",
  "key_version": 1,
  "ciphertext": "vault:v1:8xT...g=="
}
```

#### Compact URN Envelope
```text
vault-transit://vault-ent/app-production/customer-pii/vault:v1:8xT...g==
```

### 4.2 Application Dynamic Connection Pool Swapping
The backend application implements an atomic credential provider:
- **Watcher:** Inotify / fsnotify watcher monitoring `/vault/secrets/database.json`.
- **Atomic Pool Switch:**
  1. Parse new JSON credentials (`username`, `password`).
  2. Instantiate new Connection Pool $P_{new}$ and execute validation ping (`SELECT 1`).
  3. Atomically update primary active pool reference ($P_{active} \leftarrow P_{new}$).
  4. Signal graceful shutdown on $P_{old}$ (allows in-flight queries to finish; rejects new queries; closes when idle).

---

## 5. Vault Enterprise Differentiation & Governance Anchors

Beyond namespaces, the demonstration showcases high-value enterprise governance controls:

| Feature | OSS Capability | Enterprise Capability Demonstrated |
| :--- | :--- | :--- |
| **Namespaces** | Flat single-tenant mount space | Multi-tenant tenant boundary (`/app-production`) with delegated administration |
| **Root DB Credential Rotation** | Manual or custom external script | Automated scheduled root rotation without downtime |
| **Control Groups** | Not available | Multi-party authorization required before executing critical cryptographic export/seal actions |
| **Lease Count Quotas** | Not available | Rate and lease limits preventing runaway dynamic secret generation |
| **HSM / Managed Keys (PKI)** | Software-only software keys on disk/raft | PKI intermediate CA backed by Cloud KMS / HSM managed key |
| **Performance Replication** | Not available | Scalable read-token and dynamic secret generation across multi-region nodes |

---

## 6. Live Demonstration Script & UI Design

### 6.1 Demonstration Control Dashboard
The live UI features a centralized interactive visual lock state alongside real-time telemetry:

```
+-------------------------------------------------------------------------------+
|                       VAULT TRUST MIGRATION DASHBOARD                        |
|                                                                               |
|   [ 🔒 OSS LOCK ENGAGED ]  ========>>>  [ 🔒 ENTERPRISE LOCK ACTIVE ]         |
|                                                                               |
|   +-----------------------+-----------------------+-----------------------+   |
|   | 1. PKI TLS Status     | 2. DB Credential Pool | 3. Transit Records    |   |
|   | Issuer: ent-ca-v1     | Active: v-ent-user-89 | OSS Ciphertext: 0     |   |
|   | Handshake Err: 0      | OSS Leases: REVOKED   | ENT Ciphertext: 1,420 |   |
|   +-----------------------+-----------------------+-----------------------+   |
|                                                                               |
|   LIVE PROOF & METRICS                                                        |
|   * HTTP 200 OK: 100.0%       * p95 Latency: 4.2ms     * Plaintext Leaks: 0   |
|   * Old DB Auth Test: [ ACCESS DENIED - PROOF VERIFIED ]                      |
|   * Vault OSS Status: [ SEALED / TERMINATED ]                                 |
+-------------------------------------------------------------------------------+
```

### 6.2 Step-by-Step Operator Actions
1. **`01_start_baseline`**: Start backend application and launch continuous k6 traffic against Vault OSS.
2. **`02_provision_enterprise`**: Stand up Enterprise cluster, configure namespaces, AppRoles, and policies.
3. **`03_cutover_pki`**: Distribute cross-signed CA, rotate app certificate via Vault Agent, reload listener.
4. **`04_cutover_database`**: Render Enterprise dynamic credentials, swap connection pools, revoke OSS leases.
5. **`05_verify_old_db_revocation`**: Execute verification script showing immediate failure of old `v-oss-*` credential.
6. **`06_migrate_transit`**: Enable Enterprise Transit writes, execute dual-read background migration worker.
7. **`07_airlock_kv`**: Push current or all recoverable static KV-v2 versions through the isolated AirLock worker and require an exact immutable per-run proof.
8. **`08_retire_oss_client`**: Close only the application's OSS runtime route and verify uninterrupted traffic; retain OSS for the reverse portability demonstration.

---

## 7. Metrics, Verification, & Success Criteria

1. **Traffic Continuity:** Error rate during entire run remains exactly **0.00%**.
2. **Latency Degradation:** p99 latency during credential swap and Transit re-encryption stays below threshold (< 25ms delta).
3. **Lease Lifecycle Proof:** Active OSS database leases reach 0; database verification queries using old credentials return authorization failure.
4. **Data Integrity:** 100% of database records re-encrypted with `ent-key:v1` and decipherable only by Vault Enterprise.
5. **Controlled Plaintext Invariant:** Static KV plaintext may exist only transiently in AirLock process memory. It never becomes a file, environment variable, command argument, log field, HTTP response, frontend value, or persistent migration record.
