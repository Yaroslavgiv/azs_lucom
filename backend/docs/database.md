# PostgreSQL data model — Issue #12

Proposal based on specification 1.5 §9, DAT-01–04, organizational hierarchy and offline requirements. No real data or credentials. UUID primary keys may be provided by the offline client; ORM defaults generate UUIDv4. System role codes are fixed. All mutable business records have version, timestamps and nullable actor fields (system/bootstrap/import may lack an actor); the service must derive actor from authenticated identity. Dates use timezone-aware timestamps; monthly cycles use the first calendar day in the agreed business timezone.

## ER model

```mermaid
erDiagram
  ROLE ||--o{ USER : assigned
  ROLE ||--o{ ROLE_PERMISSION : grants
  PERMISSION ||--o{ ROLE_PERMISSION : includes
  MANAGEMENT ||--o{ DEPARTMENT : contains
  DEPARTMENT ||--o{ CREW : contains
  CREW ||--o{ CREW_MEMBER : includes
  USER ||--o{ CREW_MEMBER : participates
  USER ||--o{ USER_SCOPE : has
  MANAGEMENT o|--o{ USER_SCOPE : scope
  DEPARTMENT o|--o{ USER_SCOPE : scope
  REGION ||--o{ STATION : contains
  STATION ||--o{ STATION_ASSIGNMENT : history
  CREW ||--o{ STATION_ASSIGNMENT : assigned
  USER o|--o{ STATION_ASSIGNMENT : responsible
  STATION ||--o{ REQUEST : receives
  STATION ||--o{ MAINTENANCE : monthly
  STATION_ASSIGNMENT o|--o{ REQUEST : assignment
  STATION_ASSIGNMENT o|--o{ MAINTENANCE : assignment
  REFERENCE_VALUE ||--o{ CONTRACT_RULE : category
  CONTRACT_RULE o|--o{ REQUEST : governs
  REFERENCE_VALUE ||--o{ REQUEST : category
  REFERENCE_VALUE ||--o{ EQUIPMENT : category
  REQUEST ||--o{ REQUEST_STATUS_HISTORY : history
  REQUEST o|--o{ COMMENT : comment
  MAINTENANCE o|--o{ COMMENT : comment
  STATION ||--o{ EQUIPMENT : contains
  EQUIPMENT ||--o{ EQUIPMENT_HISTORY : history
  USER ||--o{ NOTIFICATION : receives
  USER o|--o{ AUDIT_EVENT : actor
  USER ||--o{ SYNC_OPERATION : submits
  SYNC_OPERATION ||--o{ SYNC_DEPENDENCY : depends
  SYNC_OPERATION ||--o| SYNC_CONFLICT : conflict
  REQUEST ||--o{ EXTERNAL_REQUEST_IDENTITY : maps
  REQUEST o|--o{ INTEGRATION_EVENT : integrates
```

Supporting tables: change_feed (ordered publication cursor), legacy_identities (namespace/entity/key → UUID). Polymorphic references in audit/sync/change feed/legacy mapping intentionally have no generic FK; service validates type and target. No warehouse, ERP or telemetry tables.

## Integrity and performance

- PK/FK/unique constraints; no cascading removal of business history. Station number unique; coordinates paired and bounded; address or coordinates required.
- One organizational scope per user_scope row, unique within scope type. Multiple scopes and specialist membership rules need approval.
- Assignment intervals are half-open [start,end); PostgreSQL GiST exclusion with btree_gist forbids overlaps for a station, including concurrent inserts. This assumes one effective crew per station; shared ownership requires a revised approved model.
- Composite FKs bind request/maintenance to assignment of the same station and equipment history to equipment/work of the same station. Assignment assignee identity, role, category kinds and temporal validity require service checks.
- Unique station/month; completed TO requires timestamp and actor, not comment or approval.
- Request lifecycle status and closure fields constrained; legal transitions, automatic assignment, versioned SLA calendars and overdue evaluation belong to application services.
- Positive quantities, revisions and versions; SQLAlchemy optimistic version checks for ORM updates. Bulk SQL does not enforce optimistic checks: future repositories must explicitly compare versions and update actor/time.
- Indexes support station/status, assignee/status, open due dates, monthly TO, assignment intervals, history, notifications and retry queue. Verify plans against agreed workloads before adding indexes.
- Sync operation UUID is the idempotency key; bind ownership and payload hash in service transactions. Dependency cycle detection and commit-ordered publication of change_feed.sequence are pending #24–26; do not generate cursor from a naive sequence that could skip uncommitted transactions.
- Audit/history tables require append-only privileges and transactional event recording in #30. No claim that ORM alone enforces immutable history or tenant authorization.

## Migration and rollback

From backend directory set AZS_DATABASE_URL using a dedicated migration credential, then:

```sh
alembic upgrade head
alembic current
alembic check
```

Initial revision uses a frozen schema snapshot under migrations/schema_v1, separate from evolving ORM metadata; never edit a deployed revision. New changes use reviewed incremental revisions. btree_gist extension requires installation permission; customer DBA may preinstall it. Downgrade to base destroys schema/data: test only on disposable DB, production recovery via verified backup and approved runbook. Do not remove shared extension.

## Legacy SQLite v5 migration plan

Existing client tables: stations (number), requests (integer id), maintenance (station_number/month), station_info, station_equipment, defect_acts, equipment_order_exports, app_meta, sync_queue, sync_map. Keep the old DB read-only and preserve pending operations and original IDs. Determine trusted source namespaces and reconcile remote mappings before import; integer IDs may collide across devices. The provided legacy_identity helper creates stable UUIDv5 for a confirmed namespace/type/key. It is not a deduplicator across different namespaces. Station number and source-system ID reconciliation must precede import.

Proposed sequence: backup and inventory → validate source and account scope → stage rows and mapping → import regions/stations and approved org/users → reconcile requests, equipment and monthly cycles → retain original closure/TO dates and unknown authors for review → reconcile outbox and remote IDs → verify row counts, references, duplicate reports and checksum → switch client only after approved recovery plan. Do not invent category, assignment, SLA, timezone, actor or completion information. Unmapped or invalid rows go to quarantine; old defect acts and export records need explicit retention mapping.

This PR does not modify Flutter SQLite or import actual data. A [local restore drill](recovery.md) covers synthetic application data. Offline migration, queue reconciliation, customer-site recovery and end-to-end migration acceptance remain open under #12/#24–26/#32. Customer decisions are required on source identity, conflict policy, retention, shared assignments and allowed legacy statuses.
