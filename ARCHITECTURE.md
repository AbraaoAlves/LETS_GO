# Architecture

This document is the high-level map for implementation. It is intentionally source-readable:
Mermaid diagrams stay in Markdown so GitHub and agents can read the same artifact.

The core architectural decision comes from [A0](./QUESTIONS_ASSUMPTIONS.md#a-language-and-core-concepts):
this is the **database layer of a live system, exercised through a CSV ingestion workflow**, not
a web API or full application layer. Postgres is the source of truth, and domain invariants are
enforced by database constraints, foreign keys, checks, and triggers, under concurrent writes.

## Runtime View

```mermaid
flowchart LR
  CSV[CSV fixture files] --> TEMP[Session TEMP staging tables]
  TEMP --> TRANSFORM[SQL transform and inserts]
  TRANSFORM --> DB[(Postgres)]

  FLYWAY[Flyway migrations] --> DB
  PIPELINE[tests/run_pipeline.sh] --> CSV
  PIPELINE --> TEMP
  PIPELINE --> ASSERTS[Acceptance assertions]
  ASSERTS --> DB

  DB --> SCHEMA[Tables, enums, FKs, checks]
  DB --> TRIGGERS[Database triggers]

  SCHEMA --> ACCEPT[Valid rows become durable data]
  SCHEMA --> REJECT[Invalid rows are rejected]
  TRIGGERS --> REJECT
```

The diagram overlays three flows; their order is fixed — **Flyway provisions the schema first**,
then `tests/run_pipeline.sh` ingests CSV fixtures and runs assertions against the live schema.

### Responsibilities

- **Flyway** owns schema history: tables, enums, constraints, checks, and triggers.
- **`tests/run_pipeline.sh`** owns the executable proof: load seed data, ingest valid CSV files, reject
  invalid CSV files, and assert the interesting invariants.
- **Temporary staging tables** are per-ingestion SQL buffers, not a durable staging subsystem.
- **Postgres** is the final guard. There is no Zod, TypeScript service layer, repository layer,
  or API validator in this design.

## Domain Model

```mermaid
erDiagram
  RESEARCHERS {
    bigint id PK
    text name
    text email UK
    text role FK
  }

  RESEARCHER_ROLES {
    text role PK
    text description
  }

  PROJECTS {
    bigint id PK
    text title UK
    text description
    project_status status
  }

  PROJECT_RESEARCHERS {
    bigint project_id FK
    bigint researcher_id FK
  }

  SAMPLES {
    bigint id PK
    text sample_code UK
    text sample_type
    timestamptz collected_at
    text storage_location
    bigint parent_sample_id FK
  }

  EXPERIMENTS {
    bigint id PK
    bigint project_id FK
    text title
    text hypothesis
    experiment_status status
    date start_date
    date end_date
    bigint predecessor_experiment_id FK
    bigint lead_researcher_id FK
  }

  MEASUREMENT_TYPES {
    text type PK
    text description
  }

  MEASUREMENTS {
    bigint id PK
    bigint experiment_id FK
    bigint sample_id FK
    text measurement_type FK
    jsonb value
    timestamptz recorded_at
    text notes
    bigint researcher_id FK
  }

  PROJECTS ||--o{ PROJECT_RESEARCHERS : has
  RESEARCHERS ||--o{ PROJECT_RESEARCHERS : collaborates_on
  PROJECTS ||--o{ EXPERIMENTS : contains
  RESEARCHERS ||--o{ EXPERIMENTS : leads
  EXPERIMENTS ||--o{ EXPERIMENTS : follows
  SAMPLES ||--o{ SAMPLES : parent_of
  EXPERIMENTS ||--o{ MEASUREMENTS : produces
  SAMPLES ||--o{ MEASUREMENTS : may_reference
  MEASUREMENT_TYPES ||--o{ MEASUREMENTS : classifies
  RESEARCHERS ||--o{ MEASUREMENTS : records
  RESEARCHER_ROLES ||--o{ RESEARCHERS : classifies
```

## Invariant Map

```mermaid
flowchart TB
  WRITABLE[B1: terminal project status is final and freezes descendants]
  IMMUTABLE[E1: measurements are immutable after insert]
  SHAPE[A1: known measurement JSONB shapes are checked]
  LINEAGE[A2/C2: lineage is append-only, so normal writes cannot form cycles]
  DATE[B3: experiment end date cannot precede start date]

  WRITABLE --> PROJECT_STATUS[projects terminal-status trigger]
  WRITABLE --> EXPERIMENTS[experiments insert/update/delete trigger, FOR SHARE]
  WRITABLE --> MEASUREMENTS[measurements insert trigger, FOR SHARE]
  IMMUTABLE --> MEASUREMENTS_MUTATION[measurements update/delete trigger]
  SHAPE --> MEASUREMENTS_CHECK[measurements value CHECK]
  LINEAGE --> LINEAGE_TRIGGERS[experiments and samples lineage update triggers]
  LINEAGE --> SELF_CHECKS[self-reference CHECKs, defence in depth]
  DATE --> EXPERIMENT_DATES[experiments date CHECK]
```

### Database-Enforced Rules

- Projects in terminal states (`completed`, `cancelled`) stay terminal. Beneath them, experiments
  can't be inserted, edited, deleted or moved in or out, and measurements can't be inserted;
  `planning` and `active` projects accept writes. The freeze triggers read the project row
  `FOR SHARE`, so a write racing a concurrent completion waits and is then rejected.
- Measurements cannot be updated or deleted through normal database writes.
- Known measurement types use a `jsonb_typeof`-based `CHECK` on `measurements.value`.
- New measurement types and researcher roles are registered as data. Hardening a type's JSONB
  shape is a `CHECK` swap (`NOT VALID`, then `VALIDATE CONSTRAINT`) when the shape is stable.
- Experiment and sample lineage are append-only: the lineage columns can't be updated, and the FK
  makes every new edge point at an existing row, so normal writes cannot form cycles. Inserts
  that supply their own ids (`OVERRIDING SYSTEM VALUE`) are the exception: one multi-row insert
  can close a loop. The self-reference `CHECK`s remain as defence in depth on that path.
- Declarative constraints carry the rest: `samples.sample_code UNIQUE` (the lab's unique specimen
  id), `researchers.email UNIQUE` (stable CSV fixture key), `projects.title UNIQUE` and
  `experiments UNIQUE(project_id, title)` (the importer's lookup keys), `project_researchers
  PK(project_id, researcher_id)` (collaboration is M:N, deduplicated), the `researcher_roles` FK,
  enum domains on the two `*_status` columns, and `NOT NULL`/FK integrity across every
  relationship.

## Ingestion Test Matrix

`tests/run_pipeline.sh` proves each invariant lives in the database: every valid fixture must be
accepted, every invalid fixture must be rejected by a specific constraint, check, or trigger.

| Entity CSV | Valid (accept) | Invalid (reject) | DB invariant |
| --- | --- | --- | --- |
| `researchers` | registered role; a newly registered role | unregistered role; NULL name | F1 `researcher_roles` FK; `NOT NULL` |
| `projects` | status in `project_status` enum | bad status; NULL title; re-import of the same title | B1 enum; `NOT NULL`; `UNIQUE(title)` |
| `project_researchers` | existing `project_title` + `researcher_email` | nonexistent researcher; duplicate pair | `NOT NULL` (unresolved key); `PK(project_id, researcher_id)` (M:N) |
| `samples` | unique `sample_code`; valid `parent_sample_code` | duplicate `sample_code`; nonexistent parent | `UNIQUE`; FK; A2 `CHECK parent <> id` |
| `experiments` | `planning`/`active` project; `end >= start`; cross-project predecessor | `end < start`; nonexistent project; write into terminal project; self-predecessor; re-import of the same title | B3 `CHECK`; B2 `CHECK`; `NOT NULL` (unresolved project); B1 freeze trigger; `UNIQUE(project_id, title)` |
| `measurements` | numeric/categorical/text; NULL sample; registered new type (stored as an object) | bad JSONB shape; `numeric_value = "12.x"`; nonexistent experiment; write under frozen project | A1 shape `CHECK`; `::numeric` cast gate; `NOT NULL` (unresolved experiment); B1 freeze; E1 immutability |

Rules that CSV rows can't exercise are tested directly against the database:

| Rule | Rejected | Still allowed (positive control) | DB invariant |
| --- | --- | --- | --- |
| Lineage is append-only (A2, C2) | rewiring an experiment predecessor or a sample parent | — | lineage `BEFORE UPDATE` triggers |
| Terminal status is final (B1) | `completed` → `active` | — | projects status trigger |
| Experiments under a terminal project are frozen (B1) | edit, delete, move out, move in | edit an active-project experiment; delete a planning-project experiment | experiments insert/update/delete trigger |
| The freeze holds under concurrency (B1) | a measurement or experiment insert racing an uncommitted completion | — | `FOR SHARE` on the project row |
| Measurements are immutable (E1) | `UPDATE`, `DELETE` | — | measurements mutation trigger |
| Known shapes are typed (A1) | a numeric value stored as a JSON string | — | `measurements_value_shape` |

The concurrency test runs two sessions. It passes only if the inserting session was seen waiting on
a lock while the completing session was open, was then rejected by the freeze trigger, and left
no row behind.

Required lookups that don't resolve become `NULL` and fail on `NOT NULL`. Optional lookups that
don't resolve become id `0` and fail on the FK. Each negative test names the constraint, column or
trigger message it expects, so a test that fails for any other reason (a missing fixture, a SQL
typo, a different constraint) is reported as a failure.

Realized executably in `tests/cases/*.sh` (CSV: `02`, `03`, `06`; direct: `03`, `04`, `05`) and
the `samples/*.csv` fixtures.

## Deliberate Non-Goals

- No web API, authentication, service classes, DTOs, or application-layer validation.
- No generated PNG/SVG architecture artifact unless a presentation needs one.
- No `experiment_samples` join table until the domain requires sample usage without a
  measurement row.
- No inventory management, depletion tracking, or sample state machine.
- No recursive lineage trigger: append-only lineage makes cycles impossible through normal writes. A recursive check
  belongs only on a future lineage-correction path.
- No RLS, roles, or grants: a single ingestion principal, so row-level policies would only evaluate
  against one superuser. Deferred until a query-time consumer with per-row access exists. The
  security model is database-resident integrity plus E1/B1 immutability; see
  [docs/security-governance.md](./docs/security-governance.md).

The build is realized in `migrations/` (Flyway schema), `seeds/seed.sql`, and `tests/`
(ingestion + assertions); see the [README Quick Start](./README.md#quick-start) (`make up` / `make test`) to run it.
