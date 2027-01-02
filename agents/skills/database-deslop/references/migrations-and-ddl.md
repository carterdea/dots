# Migrations, DDL safety, and dev/CI parity

Valid SQL can still cause downtime if it holds a blocking lock or drops a column running code reads. Load your database's dialect pack ([Postgres](dialect/postgres.md), [MySQL](dialect/mysql.md), or [SQLite](dialect/sqlite.md)) alongside this guide, plus [`strong_migrations`](https://github.com/ankane/strong_migrations) and GitLab's ["Avoiding downtime in migrations"](https://docs.gitlab.com/development/database/avoiding_downtime_in_migrations/).

## Contents

1. [Custom SQL migrations](#custom-sql-migrations)
2. [How each tool runs migrations](#how-each-tool-runs-migrations)
3. [Reviewing pending DDL](#reviewing-pending-ddl)
4. [Non-blocking indexes and constraints](#non-blocking-indexes-and-constraints)
5. [Lock queues and transaction hold time](#lock-queues-and-transaction-hold-time)
6. [Expand and contract](#expand-and-contract)
7. [Backfills](#backfills)
8. [Versioned migrations](#versioned-migrations)
9. [Testing against production's engine](#testing-against-productions-engine)

## Custom SQL migrations

Covers `#custom-sql-migrations`. When an ORM schema language can't express a `CHECK`, partial or expression index, exclusion constraint, generated column, view, trigger, RLS policy, or SQLite `STRICT` table, add it in a custom SQL migration instead of dropping the invariant:

| Tool | `CHECK` / partial unique index | Generated column | Views, triggers, RLS |
| --- | --- | --- | --- |
| **Prisma 6–7** | Custom SQL via `prisma migrate dev --create-only` (7.4+ adds preview `partialIndexes` on PG/SQLite) | Custom SQL; omit from writes (`@default(dbgenerated(...))` can break `db pull`) | Custom SQL (`views` preview is read-only) |
| **Prisma 8** | `@@check(...)` and `@@index(..., where: ...)` | `rawSql` step in the planned `migration.ts` | `@@rls` and policy blocks; views and triggers via `rawSql` |
| **Drizzle Kit** | `check()` and `.where(...)` on Postgres/SQLite; otherwise `drizzle-kit generate --custom` | `.generatedAlwaysAs(...)` | `pgView`, `pgPolicy`, and `.enableRLS()` on Postgres; triggers via `--custom` |
| **Knex / Kysely** | `knex.schema.raw(...)` or `` sql`...`.execute(db) `` | Raw SQL (`GeneratedAlways<T>` in Kysely) | Raw SQL in a migration |
| **TypeORM** | `@Check(...)`, `@Index({ where: ... })`, or `queryRunner.query(...)` | `@Column({ generatedType: 'STORED', asExpression: ... })` | `queryRunner.query(...)` |
| **Sequelize** | `queryInterface.sequelize.query(...)` | Raw SQL; mark attribute read-only | Raw SQL in a migration |
| **MikroORM** | `@Check(...)` or `this.addSql(...)` | `@Property({ generated: ... })` | `this.addSql(...)` |
| **SQL-first** (Reylo Migrate, Atlas, dbmate, Goose, `.sql`) | SQL | SQL | SQL |

Running `db pull` leaves live objects alone, but later pushes, generated migrations, or schema-built test databases silently omit SQL-only objects. Review every generated migration diff before applying it.

- **Find:** Diffs adding status, amount, or range columns with no `CHECK`, soft-delete columns beside plain `UNIQUE` constraints, and comments like `// must be one of` where the schema lacks a constraint.
- **Clear:** Constraints declared in raw custom SQL migrations alongside the ORM schema.

## How each tool runs migrations

Atomicity and online index support depend on the tool executing the SQL:

| Tool | Postgres transaction scope | `CONCURRENTLY` |
| --- | --- | --- |
| **Prisma 6–7 `migrate deploy`** | Per file, or per statement from 7.4 (see below) | Works as the sole statement in its file |
| **Prisma 8 `db migrate`** | One transaction for all pending migrations | Fails; build the index by hand first under its planned name |
| **Drizzle `migrate()`** | One transaction for all pending migrations | Fails inside `migrate()` (see [orm/drizzle.md](orm/drizzle.md)) |
| **Kysely `Migrator`** | One transaction on Postgres/MSSQL; none on SQLite/MySQL | Set `disableTransactions` or run separately |
| **Knex** | One transaction for all pending files; opting out switches batch to per-file | `export const config = { transaction: false }` |
| **Sequelize** (`sequelize-cli`, `umzug`) | Autocommit unless `up()` opens a transaction | Works outside `sequelize.transaction(...)` |
| **TypeORM** | `migrationsTransactionMode: 'all'` by default | `transaction = false` with mode `'each'` or `'none'` |
| **MikroORM** | One batch transaction (`allOrNothing: true`) or per-file (`false`) | `isTransactional(): false` (ship alone in its release) |
| **Reylo Migrate** | One transaction per file and its history row (500 ms lock timeout, then retry) | Generated automatically; runs outside a transaction, with no lock timeout and a separate history update |
| **dbmate / Goose** | One transaction per file | `-- migrate:up transaction:false` / `-- +goose NO TRANSACTION` |
| **Custom runner** | Inspect the script | Depends on the script |

Account for runner quirks before judging a migration:

- **Prisma statement splitting:** Prisma 7.4+ executes statements in `migration.sql` one by one (recover partial failures with `prisma migrate resolve`); Prisma 6 through 7.3 and unparseable files run as one implicit simple-protocol transaction.
- **Drizzle batching and journal order:** On SQLite, `migrate()` opens a deferred `BEGIN`, so `PRAGMA foreign_keys` inside a file does nothing and `PRAGMA journal_mode = wal` fails. Drizzle's `migrate()` also skips pending migrations whose journal timestamp is older than the last applied migration on another branch ([orm/drizzle.md](orm/drizzle.md)).
- **Custom apply scripts:** Inspect whether a custom runner wraps per-file or whole-batch transactions, sets `lock_timeout`, swallows "already exists" errors (skipping the rest of the file), or acquires a deploy lock against concurrent replicas.

## Reviewing pending DDL

Covers `#review-pending-ddl`. First decide which migrations are pending and state how you decided:

- **With DB access:** Compare files against the history table (`_prisma_migrations`, `prisma.ledger` on Prisma 8, `__drizzle_migrations`, `kysely_migration`, or `supabase_migrations.schema_migrations`), watching for hand-applied migrations and out-of-order timestamps.
- **Without DB access:** Treat files in the diff as pending and files already on a deploy-on-merge branch as applied. For merged PRs, judge as of the PR (fixes go in new migrations); for self-hosted apps and release trains, judge older migrations as pending; for custom runners or startup `init()` DDL, verify idempotency and concurrency guards; for PlanetScale deploy requests, review the deploy request DDL and record its id.

Check every pending migration's SQL for these hazards:

- **Batch-end schema vs. point-in-time locks:** Check persistent schema defects (missing primary keys, narrow auto-numbered keys, unindexed foreign keys, and duplicate indexes) against the schema the whole pending batch leaves. Follow renames, let a later file fix an earlier one, and attribute what survives to the introducing file. Renaming an existing duplicate index isn't a new defect, though reusing its name on a different key can be. Check lock exposure at every point inside each transaction instead: a later file can add a missing index, not undo a minute of blocked writes.
- **Follow the physical table:** Track each table through schema qualification, quoted names, renames, replacement, and runtime partitions. A newly created table taking over a live table's name is not an unused table.
- **`DROP ... CASCADE` traps:** Never append `CASCADE` to `DROP TABLE`, `DROP COLUMN`, or `DROP TYPE` in pending migrations — it silently destroys dependent views, foreign keys, and RLS policies with zero trace in the diff. Omit `CASCADE` so the database lists dependents, then drop or update them explicitly.
- **Inline checks vs. nullable foreign keys:** Adding a nullable column with `REFERENCES` and no non-null default skips scanning existing rows because every value starts `NULL`, though it still takes a brief metadata lock on both tables. An inline column `CHECK` (`ADD COLUMN ... CHECK (...)`) scans every existing row under an exclusive lock. Adding a validated foreign key to existing data blocks writes on both child and parent while scanning the child.
- **Renames turned into `DROP` + `ADD`:** Diff generators often emit destructive drop-and-add pairs when a rename coincides with a type or nullability change; rewrite as `ALTER TABLE ... RENAME COLUMN` (or expand and contract if old code still reads the old name).
- **Silent narrowing and full-table rewrites:** Casts like `timestamptz` to `date` or `numeric(10, 2)` to `numeric(10, 0)` drop precision silently; `bigint` to `integer` fails mid-deploy on out-of-range rows. Incompatible type changes, volatile defaults on populated tables, and adding `STORED` generated columns rewrite the entire table under an exclusive lock.
- **Dialect specifics:** Check [dialect/postgres.md](dialect/postgres.md) for `IF NOT EXISTS` (`42601`), `ALTER TYPE ... ADD VALUE` (`55P04`), and `timestamp(3)` rewrites; [dialect/mysql.md](dialect/mysql.md) for `INSTANT`/`INPLACE`/`COPY`, the 64-row-version `INSTANT` cap, and implicit DDL commits; and [dialect/sqlite.md](dialect/sqlite.md) for safe parent-table rebuilds.
- **Find:** In pending SQL: `drop ... cascade`, `drop column` beside a similar `add column`, narrowing `alter column ... type`, `add column ... generated always as (...) stored`, and unsafe backfills.
- **Clear:** Applied historical migrations (except broken state left behind, reported as a lead: `INVALID` indexes or unvalidated `NOT VALID` constraints).

## Non-blocking indexes and constraints

Covers `#non-blocking-ddl`. Apply these locks and phasing rules to existing tables with live traffic; small constant config tables and brand-new unused tables created in the same migration don't need them. Build live-table indexes online (`CREATE INDEX CONCURRENTLY` outside a transaction on Postgres; `ALGORITHM=INPLACE` on MySQL — see dialect packs; SQLite has no concurrent index build and holds the write lock for the build).

Roll out new constraints on large tables without scanning under a write-blocking lock:

1. Deploy writers that never produce violating rows.
2. Inspect and repair violating rows in committed batches outside DDL using authoritative data (never invent zeros or placeholders).
3. Add the constraint `NOT VALID` with a short `lock_timeout` (on Postgres, see [dialect/postgres.md](dialect/postgres.md)).
4. Repair any stragglers written before step 3.
5. Run `VALIDATE CONSTRAINT` in a **separate committed transaction**. Running `NOT VALID` and `VALIDATE` in one transaction keeps the strong lock across the whole scan — watch for runners that wrap multiple files in one batch transaction (Prisma 8, Drizzle `migrate()`, Knex, TypeORM `'all'`).

```sql
-- Rows violating a planned CHECK before adding it
select id from orders where not (total_cents >= 0) limit 20;

-- Orphaned child rows before adding a FOREIGN KEY
select c.id from comments c
where c.post_id is not null
  and not exists (select 1 from posts p where p.id = c.post_id)
limit 20;
```

## Lock queues and transaction hold time

Covers `#non-blocking-ddl`. An `ALTER TABLE` waiting behind a long query stalls every conflicting query behind it, and any work left in the same transaction keeps that lock held until `COMMIT`:

- **Bound wait time, not hold duration:** Set `lock_timeout` inside `BEGIN ... COMMIT` (never in autocommit) and retry on timeout. That bounds how long DDL waits for a lock, not how long it holds the lock afterward. Don't flag missing timeout SQL when the runner sets `lock_timeout`.
- **Keep long work outside the locking transaction:** Any slow statement after a locking `ALTER TABLE` in the same transaction keeps the altered table blocked until `COMMIT` — including a full-table `UPDATE`, `INSERT ... SELECT`, `CREATE TABLE ... AS`, repeated batches, or a scan of an unrelated table. Reading in index order isn't a bounded batch. Move lengthy work before acquiring the lock or after `COMMIT`, and keep anything left under the lock to a single-key lookup or one tiny bounded step.
- **Check hidden lock sites:** Inspect `DO` blocks, called functions, and `ALTER DOMAIN` statements too. Alter at most one large active table per transaction so locks on multiple busy tables can't deadlock concurrent queries.
- **Find:** `create index` without online/concurrent flags on live tables, `add constraint` without `not valid`, `not valid` and `validate` in one transaction, lengthy writes or scans after `alter table` in the same transaction, `alter domain`, multiple large tables locked in one transaction, and blocking DDL without a runner or SQL `lock_timeout`.
- **Clear:** Brand-new tables created in the same migration, tiny static config tables, pre-constraint repair updates that must precede a `CHECK` on small tables, and runners verified to set `lock_timeout`.

## Expand and contract

Covers `#expand-and-contract`. Previous release containers keep serving traffic during a rolling deploy. Never drop a column, rename a column, narrow a type, or tighten a constraint while running code still reads or writes it (especially under ORMs like Sequelize, TypeORM, and Prisma that select every mapped attribute by name).

Replace or retype a live column in eight steps so neither old nor new containers read stale data:

1. Add the new column as nullable (and ensure old `NOT NULL` constraints won't block later steps).
2. Deploy writers that populate **both** columns (or add a temporary trigger).
3. Drain every container running the previous old-only writer release.
4. Repair and backfill history in small committed batches outside DDL using `IS DISTINCT FROM` — not `IS NULL`, because while old-only writers were still running, a new writer could write `(blue, blue)` and a legacy writer could then overwrite only the old column to `(red, blue)`, leaving a stale non-null value in the new column:

```sql
-- Good: repairs both NULLs and rows overwritten by legacy writers
update products
set hue = color
where id > $1 and id <= $2
  and hue is distinct from color;
```

5. Verify zero rows disagree between the old and new columns.
6. Deploy new readers that **still write both columns** (preserving rollback safety while old readers drain).
7. Drain every container running old readers and rollback versions, then stop writing the old column.
8. Drop the old column in a later deploy.

Handle enums and JSON checks with the same multi-release discipline:

- **Enums:** Add new enum values one release before code writes them or queries `= ANY($1::status[])` (otherwise earlier schemas throw `22P02` and old containers read unknown values). Compare as `::text` when passing app enums, and add safe `switch` defaults.
- **JSON Schema / `CHECK`:** Widen the constraint to accept old and new shapes, deploy readers for both, switch writers and backfill, then tighten the constraint last.
- **Find:** Pending `DROP COLUMN`, `RENAME COLUMN`, or narrowing `ALTER ... TYPE` on columns the previous release still queries, and dual-write repair backfills filtering only `WHERE new_col IS NULL`.
- **Clear:** Dropping or renaming columns already stopped and unreferenced in the deployed release, and `WHERE new_col IS NULL` backfills on append-only columns never updated by legacy writers.

## Backfills

Run every backfill in small committed batches outside DDL transactions, guarded against overwriting newer live writes:

- **Never backfill only at container start (`migrate && start`):** Old containers keep mutating rows during rollout, so rows transitioning mid-deploy miss the snapshot. Re-run after cutover or handle missed rows in application code.
- **Match application predicates exactly:** A backfill's `WHERE` clause writes permanent state once; compare every condition against the application rule it mirrors (for example, checking "any version ever executed" vs. "current version executed").
- **Backfill derived records for existing states:** When a deploy adds a handler that creates a record on state transition, rows already in that state won't re-enter the handler — backfill them or generate the record on demand.
- **Find:** Unbatched or unguarded backfills, startup-command backfills, and new per-state records with no backfill for pre-existing rows.
- **Clear:** Batched idempotent scripts run after old writers drain and verified against authoritative rows.

## Versioned migrations

Covers `#versioned-migrations`. Change shared and production schemas exclusively through versioned, immutable migrations:

- **Ban runtime auto-sync and pushes:** Flag TypeORM `synchronize: true`, Sequelize `sync({ alter: true })`/`force: true`, MikroORM `updateSchema()`, and `prisma db push` (`prisma db update` on Prisma 8), `drizzle-kit push`, or `reylo db push` in deploy scripts or CI targeting shared databases.
- **Never edit applied migrations:** Write a new migration instead so existing databases don't drift from fresh installs.
- **Keep cluster setup out of migrations:** Statements like `ALTER SYSTEM`, `CREATE DATABASE`, and cross-database writes break ephemeral CI databases; create roles in a bootstrap script.
- **Direct connections and deploy locks:** Point migrators at a direct URL (not a transaction pooler). Drizzle, TypeORM, MikroORM, and `umzug` take no migration lock, so run them as a single release step or wrap them in an advisory lock.
- **Target-based safety gates:** Guard `reset`, `wipe`, and `--accept-data-loss` by target database identity and explicit opt-in rather than a `CI` environment variable.
- **Find:** `synchronize:`, `.sync(`, `updateSchema(`, `db push`, `db update`, and `drizzle-kit push` across code, Dockerfiles, CI workflows, and `package.json`, and destructive scripts gated solely on `CI=true`.
- **Clear:** Push commands targeting only local or throwaway CI databases, and destructive scripts checking explicit disposable target identity.

## Testing against production's engine

Covers `#production-engine-parity`. Match dev and CI databases to production's engine, target version, and environment:

- **Engine and target version parity:** SQLite in tests against Postgres or MySQL in production hides type, null, locking, transactional-DDL, and syntax bugs. Match production's target version and server settings, not only the same major — even patch releases change online-DDL behavior (a `text` `utf8mb4` change with `LOCK=NONE` passed on MySQL 8.4.11 and failed on 8.4.13, while the unhinted statement passed).
- **Environment parity:** Match extensions (`pg_jsonschema`, `pg_trgm`, `btree_gist`, `pgcrypto`), collation, `TimeZone`, MySQL `sql_mode`, and non-superuser runtime roles. Don't judge query plans or locks on 10-row seeds.
- **Fresh and upgrade replay:** Replay migrations both from an empty database and over the previous schema with realistic legacy rows (never unmasked production PII in untrusted PRs). Pair each invariant with accept and reject tests.
- **Find:** `sqlite` or `:memory:` in test config for Postgres/MySQL apps, older CI database images, missing extensions, and mocked clients in tests covering `23505`, `P2002`, or `ER_DUP_ENTRY`.
- **Clear:** Unit tests using mocks alongside integration tests on the real engine; only constraint-dependent logic tested solely against mocks is a defect.
