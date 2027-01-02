# Drizzle extension pack

*Verified: 2027-01-01 (drizzle-orm 0.45 / 1.0-rc and drizzle-kit; Postgres, MySQL, and SQLite)*

Query, type-cast, transaction, migration, and driver checks for Drizzle ORM and drizzle-kit.

## 1. Guard against dropped `undefined` filters and over-selected columns `[audit]` `#dropped-filters-and-projection`

Core: `#missing-filter-values`, `#protect-secrets-and-columns`. Drizzle drops `.where(undefined)` completely and collapses `and(undefined, undefined)` to nothing, turning a scoped write into a table-wide mutation:

```ts
// Deletes every row in invoices when tenantId is undefined
await db
  .delete(invoices)
  .where(tenantId ? eq(invoices.tenantId, tenantId) : undefined);
```

Validate required scoping values before building the query, keep at least one required tenant or owner predicate outside any optional filter array, and pass an explicit column object instead of `db.select().from(users)` on tables holding secrets or tokens:

- **Find:** Calls to `.where(` fed by a ternary or helper that can return `undefined`, `and(...conditions)` where every condition is optional on `.update()` or `.delete()`, and bare `db.select().from(...)` on credential or secret tables.
- **Clear:** Required tenant predicates placed unconditionally outside optional filter arrays, and explicit column objects passed to `db.select({ id: users.id, ... })`.

## 2. Treat `$type<T>()` and `sql<T>` as unchecked casts, and parameterize raw SQL `[audit]` `#type-casts-and-raw-sql`

Core: `#sql-invariants`, `#lossless-decoding`, `#parameterize-raw-sql`. Both `$type<T>()` and typed `sql` templates exist only in TypeScript: they emit no SQL constraint and perform no runtime conversion:

```ts
// Bad: pg returns "42", so row.count + 1 evaluates to "421"
const [row] = await db
  .select({ count: sql<number>`count(*)` })
  .from(orders);

// Good: cast in SQL or parse explicitly
const [safe] = await db
  .select({ count: sql<number>`count(*)::int` })
  .from(orders);
```

Unlike tagged templates, `sql.raw(input)` splices text straight into SQL; pick dynamic identifiers from a fixed allowlist and pass them to `sql.identifier(name)`. A `$type<T>()` on a JSON column that already has a `CHECK`, or whose shape no code branches on, is a lead at most:

- **Find:** Unbacked `$type<` annotations, `` sql<number> `` over `count(` or `sum(`, and `sql.raw(` with any non-literal argument.
- **Clear:** Numeric expressions cast in SQL or wrapped in `Number(...)` or `.mapWith(Number)`, allowlisted `sql.identifier(name)` calls, and `$type<T>()` backed by a SQL `CHECK`.

## 3. Keep transactions on `tx`, match driver semantics, and configure poolers `[audit]` `#transactions-and-drivers`

Core: `#single-transaction-handle`, `#pools-errors-and-timeouts`. Route every query inside a Drizzle transaction through `tx`, never swallow database errors without rethrowing or calling `tx.rollback()`, and check the underlying driver setup:

- **Synchronous SQLite (`better-sqlite3`):** Drizzle transactions are synchronous. An `async` callback throws, rolls back statements before the first `await`, and runs everything after the `await` outside any transaction; pass `{ behavior: "immediate" }` whenever the callback reads before writing.
- **HTTP drivers (`neon-http`, Cloudflare D1):** No interactive transactions exist; group atomic writes with `db.batch([...])`.
- **Prepared statements on `postgres.js`:** Unlike `drizzle-orm/postgres` (which disables prepared statements on port `6543`), the widely used `drizzle-orm/postgres-js` requires explicit `{ prepare: false }` on `postgres(...)` behind PgBouncer before 1.21 ([driver/postgres-js.md](../driver/postgres-js.md), [platform/pgbouncer.md](../platform/pgbouncer.md)).
- **Underlying `pg.Pool` listeners and timeouts:** Passing a `pg.Pool` to `drizzle(pool)` still requires attaching `pool.on("error", ...)` and configuring connection, statement, and idle-in-transaction timeouts ([driver/pg.md](../driver/pg.md)).
- **Find:** Outer `db.` calls inside a `tx` callback, caught errors without `tx.rollback()`, `async` callbacks on `better-sqlite3`, `drizzle-orm/postgres-js` behind PgBouncer without `prepare: false`, and `drizzle(pool)` missing `pool.on("error", ...)`.
- **Clear:** Writes routed through `tx`, synchronous `better-sqlite3` callbacks with `{ behavior: "immediate" }`, `db.batch([...])` on HTTP drivers, and verified pooler and timeout config on the underlying driver.

## 4. Lock rows with `FOR NO KEY UPDATE` and handle upsert conflicts explicitly `[audit]` `#row-locks-and-upserts`

Core: `#guarded-writes`, `#safe-upserts`. Choose the narrowest row lock on `tx` and handle empty conflict returns explicitly:

```ts
// onConflictDoNothing().returning() returns [] on conflict
const [row] = await tx
  .insert(customers)
  .values(data)
  .onConflictDoNothing()
  .returning();
if (!row) {
  // re-select the existing row, or use onConflictDoUpdate
}
```

Check row-lock modes, conflict targets, and update guards on every write path:

- **Row locks:** Use `.for("no key update")` when updating non-key columns on a referenced parent so child foreign-key inserts aren't blocked; reserve `.for("update")` for key updates or deletes, and `.for("update", { skipLocked: true })` for queues.
- **Conditional conflict updates:** Pass `setWhere` to `onConflictDoUpdate({ target, set, setWhere })` to claim stale rows without overwriting active ones.
- **Partial unique indexes:** An untargeted `onConflictDoNothing()` matches any unique index or primary key. When targeting a partial unique index explicitly, pass the matching `targetWhere` (`where` in older versions) or Postgres throws `42P10`.
- **Find:** Calls to `.for("update")` on referenced parents when only non-key columns change, `onConflictDoNothing().returning()` assuming a row is returned, and targeted `onConflictDoUpdate` on a partial unique index missing `targetWhere`.
- **Clear:** Parent updates using `.for("no key update")`, explicit empty-result handling after `onConflictDoNothing()`, and matching `targetWhere` predicates.

## 5. Audit migration batching, journal order, and SQLite table rebuilds `[audit]` `#migrations-and-sqlite-rebuilds`

Core: `#custom-sql-migrations`, `#review-pending-ddl`, `#non-blocking-ddl`, `#versioned-migrations`. Check which runner executes the generated SQL files before judging transaction scope ([migrations-and-ddl.md](../migrations-and-ddl.md#how-each-tool-runs-migrations)), since many projects pair generated files with a custom apply script:

- **Batch transactions:** Drizzle's `migrate()` wraps all pending migrations in one transaction (and a deferred `BEGIN` on synchronous SQLite). It takes no migration lock, so concurrent deploys can run the same pending files twice.
- **Late-merged migrations before 1.0:** Before Drizzle 1.0, `migrate()` and `drizzle-kit migrate` run only files whose `when` timestamp in `meta/_journal.json` is later than the newest applied migration's. When two branches each add a migration and the older branch merges last, a database that ran the newer one skips the older migration with exit 0 while a fresh CI database runs both — merge the base branch first and regenerate the migration, or run `drizzle-kit check`, which warns when `when` isn't increasing.
- **Concurrent indexes:** Postgres refuses `CREATE INDEX CONCURRENTLY` inside `migrate()`'s batch transaction. If a file exits the transaction early with `COMMIT;` and `--> statement-breakpoint`, everything after it runs non-transactionally and must stay safe to re-run even after an `INVALID` index; otherwise run it as a separate step.
- **Renames, pushes, and SQL-only objects:** Review `drizzle-kit generate` output for `DROP COLUMN` and `ADD COLUMN` pairs that lose data on renames, and never run `drizzle-kit push` against production or shared databases. Postgres schemas support `pgPolicy`, `.enableRLS()`, and `pgView`; write exclusion constraints, triggers, `NOT VALID` constraints, and backfills in `drizzle-kit generate --custom`.
- **SQLite table rebuilds:** Migrations from `drizzle-kit` emit `PRAGMA foreign_keys=OFF` and `ON` inside migration SQL, which does nothing inside `migrate()`'s open transaction so `DROP TABLE` cascades away child rows. Disable `foreign_keys` on a dedicated runner connection before beginning, run `PRAGMA foreign_key_check` inside the transaction before committing (using a custom runner if `migrate()` cannot gate commit), and restore and verify `foreign_keys` afterward.
- **Find:** Deploy scripts running `drizzle-kit push`, `when` timestamps in `meta/_journal.json` no later than the preceding entry before 1.0, pending SQLite table rebuilds on referenced parents, `COMMIT;` inside migration files, and `DROP COLUMN` beside a similar `ADD COLUMN`.
- **Clear:** Late-merged migrations on Drizzle 1.0+ or Wrangler's D1 runner (which track migrations by name), custom SQLite runners verifying `PRAGMA foreign_key_check` before commit, and reviewed `drizzle-kit generate` diffs with no destructive renames.

## 6. Match timestamp parsing and avoid per-row loops `[audit]` `#decoding-and-query-shape`

Core: `#lossless-decoding`, `#temporal-types`, `#bounded-keyset-pagination`, `#eliminate-n-plus-one`. Check timestamp parsing whenever Drizzle shares a database with raw driver queries, and keep list queries bounded and set-based:

- **Zoneless Postgres `timestamp`:** Drizzle parses zoneless `timestamp` as UTC, while `postgres.js` parses it in the process's local time zone, so `db.execute` and Drizzle queries can disagree on the same column.
- **SQLite timestamps:** Columns using `integer({ mode: "timestamp" })` store whole seconds; add an `id` tiebreaker for keyset cursors or use `mode: "timestamp_ms"`.
- **Find:** Queries inside `for` loops or `Promise.all(rows.map(...))`, per-row inserts where `.values(batch)` works, list queries without `.limit(`, and mixed Drizzle and raw `postgres.js` reads over zoneless `timestamp` columns.
- **Clear:** Two or three fixed queries in sequence, relational `db.query.*.findMany({ with: ... })` calls (which compile to one statement with lateral subqueries), and `TIMESTAMPTZ` columns read consistently across clients.
