# Reylo extension pack

*Verified: 2027-01-01 (Reylo 0.10–0.13 and `main`: `.sql`, adapters, lint, and Migrate)*

Audit and design checks for Reylo SQL imports, adapter transaction handles, analysis caches, query linting, and Reylo Migrate.

## 1. Audit authorization, races, and bounds past type-check coverage `[audit]` `#type-check-coverage`

Core: `#authorize-every-id`, `#guarded-writes`, `#null-and-range-traps`, `#bounded-keyset-pagination`. Reylo infers parameter types, column types, nullability, and Postgres conflict targets from the database, and query return types follow cardinality:

| Rows returned | `Materialize` result type |
| --- | --- |
| Exactly one (`one`) | `Row` |
| At most one (`maybeOne`) | `Row` or `null` |
| Any number (`many`) | `Row[]` |
| None (`none`, a write without `RETURNING`) | `void` |

Focus audits on what the type checker cannot verify:

- **Authorization and tenancy:** Confirm by-id `SELECT`, `UPDATE`, and `DELETE` files filter by session tenant (`and tenant_id = :tenantId`) and resolve tenants by immutable ids rather than `name = :owner limit 1`.
- **Read-modify-write races:** Two separate `.sql` files (such as `getAccount.sql` then `setBalance.sql`) still need `FOR UPDATE` (or `FOR NO KEY UPDATE`), a version check, or one guarded `UPDATE ... WHERE` statement.
- **Pagination bounds:** Check that list files carry both a `LIMIT` and a keyset predicate; a caller-controlled `:since` parameter is not a bound.
- **Empty array checks:** Flag `if (!rows)` on `many` (`Row[]`) results, since arrays are always truthy.
- **Find:** Unscoped by-id `.sql` files, separate read-then-write `.sql` pairs without row locks or version predicates, list `.sql` files missing `LIMIT` or keyset tiebreakers, and `if (!rows)` checks on array results.
- **Clear:** Tenant-scoped `.sql` queries, single guarded `UPDATE ... WHERE` or locked read-modify-write pairs, bounded keyset queries, and `rows.length === 0` checks.

## 2. Route transactional calls through `tx` and keep savepoints on one handle `[audit]` `#transaction-handles-and-savepoints`

Core: `#single-transaction-handle`. Both adapter calls (`db.run(query, params)`) and older query-method calls (`query.run(pool, params)`) accept any compatible pool, adapter, or transaction handle, so calling the outer handle inside a transaction callback compiles and commits outside `tx`:

```ts
// Compiles, but debitBalance commits on the outer adapter outside tx
await db.transaction(async (tx) => {
  await tx.run(insertOrder, { tenantId, totalCents });
  await db.run(debitBalance, { tenantId, amount: totalCents });
});
```

Inspect error handling, savepoints, and synchronous SQLite drivers inside transactions:

- **Error-valued `tx.try(...)`:** Calling `tx.try(query, params)` returns `{ value }` or `{ error }` on database errors. Inside a Postgres transaction, it runs the statement on a savepoint so the surrounding transaction carries on; on MySQL, a deadlock (`1213`) still rolls back the whole transaction.
- **Nested savepoints vs. second transactions:** Calling `tx.transaction(async (nested) => ...)` opens a nested savepoint on the same transaction handle and is safe. Opening a second `db.transaction(...)` or `pool.transaction(...)` inside a callback checks out another connection outside `tx` and is a defect.
- **Synchronous SQLite (`better-sqlite3`):** Transactions on `better-sqlite3` are synchronous. Calling `.runSync(db, ...)` inside an `async` transaction callback (or passing an `async` callback) throws and runs writes after the first `await` outside any transaction.
- **Find:** `db.run(`, `db.try(`, `db.transaction(`, `.run(pool,`, `.run(db,`, and `.runSync(db,` inside transaction callbacks, unawaited `.run(` or `.try(` calls, `async` callbacks on `better-sqlite3`, and helpers that open a second transaction on `db` or `pool`.
- **Clear:** Transactional calls routed through `tx.run(` or `tx.try(`, nested savepoints opened on `tx.transaction(`, and synchronous callbacks on `better-sqlite3`.

## 3. Isolate per-query decoding and preserve lossless cursors `[audit]` `#decoding-and-cursors`

Core: `#lossless-decoding`. Reylo attaches per-query type overrides on `.run()` and `.try()`, separating its decoding from raw driver calls:

- **Parser isolation:** A global `pg.types.setTypeParser(...)` does not affect `.run()` or `.try()`. Direct `pool.query(...)` calls still apply driver defaults and global parsers, so audit them separately.
- **Serialization and cursors:** Convert `bigint` values before `JSON.stringify`, and pass timestamp strings (not `Date`, which drops microseconds) back as keyset cursors.
- **Find:** `JSON.stringify` over rows carrying `bigint` columns, `Date` objects passed back as keyset cursors, and direct `pool.query(` calls assumed to inherit Reylo's per-query decoding.
- **Clear:** Explicit string serialization for `bigint` fields, raw timestamp strings preserved as keyset cursors, and raw driver calls audited separately.

## 4. Enforce live analysis with `REYLO_REQUIRE_LIVE=1` in CI `[audit]` `#analysis-cache-and-live-ci`

Core: `#production-engine-parity`. Inferred types hold only when `.reylo.yaml` points at a database matching production's engine, major version, and migrations, and the analysis cache lives at `reylo/.cache/`:

```sh
REYLO_REQUIRE_LIVE=1 tsc --noEmit --runExternalCode
```

Export `REYLO_REQUIRE_LIVE=1` in the CI process environment against a freshly migrated database so CI fails whenever the live server is unreachable instead of falling back to `reylo/.cache/` or `REYLO_OFFLINE=1`.

- **Find:** CI workflows that omit `REYLO_REQUIRE_LIVE=1`, set `REYLO_REQUIRE_LIVE` inside `.env` or `.reylo.yaml`, run type checks under `REYLO_OFFLINE=1`, or point `.reylo.yaml` at an older major version or different engine than production.
- **Clear:** CI jobs that migrate a scratch database matching production's engine and version and run type-checking with `REYLO_REQUIRE_LIVE=1`.

## 5. Audit Reylo Migrate transactions, lock gates, and live dry runs `[audit]` `#reylo-migrate-safety`

Core: `#review-pending-ddl`, `#non-blocking-ddl`, `#expand-and-contract`, `#versioned-migrations`. Projects on Reylo Migrate keep schema definitions, migrations, and the lock file together, and what a failed deploy leaves behind depends on the database:

| Database | Commits together | Lock waits |
| --- | --- | --- |
| Postgres | Each file and its history row | 500 ms, then retry |
| MySQL | Data changes and their history row; each DDL statement commits on its own | 1 second for a file with one DDL statement |
| SQLite | Each file and its history row, in `BEGIN IMMEDIATE` | SQLite's busy wait |

Check these cases in `reylo/schema.sql`, `reylo/migrations/`, `reylo.lock`, and pending migration files:

- **Postgres statements that run alone:** Both `CREATE INDEX CONCURRENTLY` and `REINDEX CONCURRENTLY` run outside a transaction, with no lock timeout. History is updated in a separate step, and if the build fails, Reylo drops the `INVALID` index it left.
- **MySQL files with several DDL statements:** A failure partway leaves the earlier statements in place. Generated migrations hold one schema change each, so check hand-written files; an interrupted deploy does not re-run on its own.
- **SQLite foreign keys:** Reylo turns `PRAGMA foreign_keys` off before the transaction and runs `PRAGMA foreign_key_check` before commit.
- **Generated and manual DDL:** On Postgres, `reylo migrate new` creates indexes `CONCURRENTLY` and splits new constraints into `NOT VALID` and `VALIDATE` files. Audit `#non-blocking-ddl` and `#expand-and-contract` on `--blocking` migrations and hand-edited SQL.
- **Blocking-write gate (`main`, after 0.13.0):** Passing `--blocking` to `migrate new` writes a per-table `-- blocks writes: <table_name>` comment. On Postgres and MySQL, `reylo migrate deploy --dry-run` refuses confirmed unacknowledged full-read write blocks on the locked table, including hand-edited SQL, `DO` blocks, functions, `ALTER DOMAIN`, and full-table scans of that table after `ALTER TABLE`. Name both tables of a blocked foreign key and the partitioned parent rather than each partition.
- **Blocking-write limits:** Uncertain lock checks warn rather than fail, real deploys skip this gate, and the check doesn't catch slow scans of unrelated tables or repeated batches left in the same locking transaction. Adding `-- blocks writes:` does not make DDL online, and neither `--allow` nor `--force` authorizes blocking writes.
- **Pending status:** The `reylo.lock` file lists every migration, not which ones have applied. Find pending files from the deploy pipeline or history table, and audit external migrations under [migrations-and-ddl.md](../migrations-and-ddl.md).

In CI, test pending migrations in a shadow database against current queries and a checkout of the deployed release. Testing only new code misses dropped columns that live code still reads and live inserts missing newly required columns:

```sh
reylo migrate deploy --dry-run -- reylo lint queries
reylo migrate deploy --dry-run -- reylo lint live/queries
```

- **Find:** `reylo db push` against a shared database, `--blocking` or `-- blocks writes:` on large live tables, multi-DDL hand-written MySQL files, and CI missing the live-checkout dry run.
- **Clear:** `reylo db push` limited to throwaway local databases, `--blocking` on brand-new or tiny static tables, and CI running both current and live-checkout dry runs.

## 6. Review schema lint rules and every opt-out `[audit]` `#schema-lint-and-opt-outs`

Core: `#normalize-and-key-tables`, `#temporal-types`, `#dialect-types-and-names`, `#index-joins-and-fks`. Schema lint (on main after 0.13.0) compares the schema before and after the whole pending batch, so it ignores existing problems, follows renames, and lets a later file fix an earlier one:

| Rule | Behavior | Scope |
| --- | --- | --- |
| `missing-primary-key` | Refuses | Tables without a primary key |
| `duplicate-index` | Refuses | Redundant non-unique indexes |
| `int-key` | Refuses | Auto-numbered keys narrower than `bigint` (omitted on SQLite and Turso) |
| `unindexed-foreign-key` | Refuses | Foreign keys with no usable index (omitted on MySQL) |
| `timestamp-without-time-zone` | Warns | Postgres `timestamp` columns without a time zone |
| `json-not-jsonb` | Warns | Postgres `json` columns |

Audit where schema lint runs and every opt-out, because none of them allows drops or blocking writes:

- **When it runs (`main`, after 0.13.0):** Runs during `migrate new`, `db push`, and dry-run deploys; real deploys and `migrate dev` skip it.
- **One run:** Passing `-a` or `--allow` to `migrate new` or `db push` accepts that run's findings. With `db push --watch`, it covers every save until the command stops.
- **One file:** A leading `-- allow: <rule>` line accepts one rule in that migration. Running `migrate new` with `--allow` writes these lines, and hand-written files can carry them too.
- **Whole project:** The `migrate.allow` setting in `.reylo.yaml` takes rule names or `all`.
- **Deploys:** There is no `--allow` flag on `migrate deploy`, with or without `--dry-run`. A dry run honors only the file lines and `migrate.allow`.
- **Find:** Unexplained `migrate.allow: all` settings and broad `-- allow:` lines in pending migrations.
- **Clear:** Targeted single-rule `-- allow: <rule>` annotations backed by an intentional schema decision (such as a local wall-clock `timestamp` column paired with an IANA zone).

## 7. Verify `reylo lint` query-plan coverage across dialects `[audit]` `#query-lint-coverage`

Core: `#index-usable-predicates`, `#index-joins-and-fks`. Running `reylo lint` checks `.sql` files against the database for errors; on Postgres, MySQL, and SQLite it also reads query plans to find unindexed filters and joins, whereas SQL Server and ClickHouse get error checks only:

- **Postgres referenced-table writes (`main`, after 0.13.0):** Checks whether writes to a referenced table scan referencing tables across `DELETE`, `MERGE`, `INSERT ... ON CONFLICT DO UPDATE`, and updates to referenced columns. It follows foreign-key actions, checks every partition, and accepts a partial index on `WHERE fk IS NOT NULL`, while skipping updates to other columns.
- **SQLite referenced-table writes (`main`, after 0.13.0):** Plans each write with `PRAGMA foreign_keys = ON`, so the plan includes the referencing tables.
- **Unchecked writes:** When permissions or RLS hide what the check needs, the write is left unchecked, so review its indexes by hand.
- **Audit scope:** A CI gate on `reylo lint` covers `.sql` files only. Review indexes by hand for raw driver queries, SQL Server and ClickHouse, the existing schema, and writes left unchecked.
- **Find:** CI workflows that skip `reylo lint` or `migrate deploy --dry-run`, `.sql` queries outside the linted directory, and writes left unchecked by permissions or RLS.
- **Clear:** Linted `.sql` directories gated in CI on Postgres, MySQL, or SQLite with full catalog visibility for the lint role.

## 8. Parameterize raw SQL bypasses outside `.sql` files `[audit]` `#raw-sql-bypasses`

Core: `#parameterize-raw-sql`. When code bypasses `.sql` files via `pool.query(...)` or `sql.unsafe(...)`, neither the type checker nor `reylo lint` inspects the statement, so audit every call site for string interpolation and unvalidated dynamic identifiers:

- **Find:** Raw `pool.query(` or `sql.unsafe(` call sites interpolating user input or unvalidated identifiers.
- **Clear:** Raw calls with constant SQL text or allowlisted identifier fragments and every dynamic value bound as a parameter.
