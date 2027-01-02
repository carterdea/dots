# Prisma extension pack

*Verified: 2027-01-01 (Prisma 8.0 on Postgres) and 2026-12-14 (Prisma 6 and 7; Postgres, MySQL, and SQLite)*

Schema, transaction, migration, and query checks across Prisma 6, 7, and 8 — check the version first, since `contract.prisma` and `@prisma/orm-postgres` mark the Prisma 8 rewrite while `@prisma/client` marks Prisma 6 or 7.

## 1. Guard against dropped filters and unscoped writes `[audit]` `#dropped-filters`

Core: `#missing-filter-values`. Prisma 6 and 7 omit any `where:` field set to `undefined` at any depth unless `strictUndefinedChecks` is enabled, so a missing tenant id widens the write:

```ts
// Prisma 6 and 7: deletes every draft when tenantId is undefined
await prisma.invoice.deleteMany({
  where: { tenantId: req.user?.tenantId, status: "draft" },
});
```

Prisma 8's `db.orm` throws `ORM.ARGUMENT_INVALID` on `undefined` filters and refuses writes with no filter (`ORM.WHERE_MISSING`), yet two gaps remain:

- **Conditional scopes on Prisma 8:** Writing `.with((q) => tenantId !== undefined && q.where({ tenantId }))` drops the tenant scope whenever another filter is present.
- **Unfiltered `db.sql` writes:** Updating or deleting through `db.sql` with no `.where(...)` hits every row in the table.
- **Required scoping values:** Parse scoping values into required variables before building the query, attach optional branches only when present, or pass `Prisma.skip` on Prisma 6 and 7 when omitting a field intentionally; see [access-and-tenancy.md](../access-and-tenancy.md#missing-filter-values) for relation-filter edge cases.
- **Find:** Optional or nullable session fields passed into `where:`, missing `strictUndefinedChecks` in `generator client`, Prisma 8 `.with(...)` guards around required tenant filters, and `db.sql` updates or deletes without `.where(`.
- **Clear:** Required scoping values parsed before the query, and Prisma 8 `db.orm` calls whose tenant predicate sits unconditionally in `.where(...)`.

## 2. Parameterize raw SQL and escape `LIKE` wildcards `[audit]` `#raw-sql-and-like`

Core: `#parameterize-raw-sql`, `#index-usable-predicates`. Prisma's unsafe raw helpers splice strings straight into SQL, and its string filters leave `LIKE` wildcards unescaped. Use tagged templates and fixed identifier allowlists:

| Avoid | Use |
| --- | --- |
| `$queryRawUnsafe`, `$executeRawUnsafe`, `Prisma.raw(input)` | Tagged `` prisma.$queryRaw`...` ``, `Prisma.sql`, or Prisma 8 `` db.raw.sql`...` `` |
| Interpolated `IN (...)` lists | `Prisma.join(ids)` |
| Dynamic `ORDER BY` strings from requests | Fixed `Record<string, Prisma.Sql>` or `switch` lookup |

Trace every raw escape hatch and string filter back to its input before flagging it:

- **Parameterized `*Unsafe` calls:** Both `$queryRawUnsafe` and `$executeRawUnsafe` accept separate parameter arguments, so verify whether user input reaches the SQL string itself before raising a finding.
- **Unescaped `LIKE` wildcards:** Prisma's `contains:` and `startsWith:` filters do not escape `%` or `_` in user input (and emit no `ESCAPE '\'` clause on SQLite), allowing `%` to match every row and trigger full scans.
- **Find:** Calls to `$queryRawUnsafe`, `$executeRawUnsafe`, or `Prisma.raw(` interpolating request data, plus unescaped user input passed into `contains:` or `startsWith:`.
- **Clear:** Constant SQL strings, closed-set allowlisted identifiers, parameterized `*Unsafe` calls with no interpolated user input, and `LIKE` inputs escaped explicitly (with `ESCAPE` on SQLite).

## 3. Scope transactions, timeouts, guarded writes, and upserts `[audit]` `#transactions-and-guarded-writes`

Core: `#single-transaction-handle`, `#guarded-writes`, `#safe-upserts`, `#post-commit-side-effects`. Route every query inside an interactive transaction through the transaction handle, and keep network calls like Stripe, email, and HTTP APIs outside the callback:

```ts
// Bad: outer prisma commits at once; HTTP call holds locks
await prisma.$transaction(async () => {
  await prisma.order.update({ where: { id }, data: { status: "paid" } });
  await sendReceiptEmail(order);
});

// Good: commit on tx first, then run side effects outside
await prisma.$transaction(async (tx) => {
  await tx.order.update({ where: { id }, data: { status: "paid" } });
});
await sendReceiptEmail(order);
```

Check how timeouts, guarded writes, and upsert conflict errors differ between Prisma 6–7 and Prisma 8:

- **Transaction timeouts:** Prisma 6 and 7 default interactive transactions to `maxWait: 2000` ms and `timeout: 5000` ms (`P2028`). Prisma 8's `db.transaction(async (tx) => ...)` has no default timeout unless `{ timeout }` is passed, so a slow call holds locks indefinitely.
- **Guarded writes on Prisma 6 and 7:** Calling `prisma.x.update({ where: { id, status: "pending" } })` throws `P2025` if the row already changed; `updateMany` returns `{ count }` for the same precondition check.
- **Prisma 8 `updateFirst` race:** Both `updateFirst` and `deleteFirst` return `null` on no match instead of throwing `P2025`. Without the primary key or a unique field in the filter, `updateFirst` runs `SELECT id` and then `UPDATE` by id alone, letting concurrent workers race on the same row — include `id` or a unique key in the filter, or read with `.forUpdate({ skipLocked: true })` inside a transaction.
- **Upserts and error codes:** Back every upsert with `@unique` or `@@unique`. Prisma 6 and 7 can fall back to read-then-insert and collide with `P2002` on concurrent first inserts, whereas Prisma 8 uses native `ON CONFLICT` and surfaces `sqlState` `23505` rather than `P2002` — flag leftover `P2002` or `P2025` checks on Prisma 8.
- **Find:** Callbacks like `$transaction(async () =>`, outer `prisma.` or `db.` calls inside `tx`, `fetch(` or SDK calls inside transactions, Prisma 8 `db.transaction` without `{ timeout }`, `updateFirst` filtering only on non-unique columns, and `P2002` or `P2025` checks on Prisma 8.
- **Clear:** Writes routed through `tx`, explicit `{ timeout }` on Prisma 8 transactions, `updateFirst` keyed by `id` or backed by `.forUpdate({ skipLocked: true })`, and `sqlState === "23505"` handling on Prisma 8.

## 4. Manage migrations, direct URLs, and transaction scope by version `[audit]` `#migrations-and-runner-scope`

Core: `#custom-sql-migrations`, `#review-pending-ddl`, `#non-blocking-ddl`, `#versioned-migrations`. Prisma's schema capabilities, connection configuration, and migration transaction scope differ across versions ([migrations-and-ddl.md](../migrations-and-ddl.md#how-each-tool-runs-migrations)):

- **SQL-only invariants:** Prisma 6 and 7 lack `CHECK`, triggers, exclusion constraints, and RLS, so draft them with `prisma migrate dev --create-only` (Prisma 7.4+ adds preview `partialIndexes` on Postgres and SQLite — check the installed feature flag and provider before prescribing raw SQL). Prisma 8 declares `@@check(...)`, `@@index(..., where: ...)`, and `@@rls` policy blocks natively; put triggers, views, and generated columns in a `rawSql` step of the planned `migration.ts`.
- **Direct migration URL on Prisma 7:** Prisma 7 removed `url` and `directUrl` from `schema.prisma` in favor of `datasource.url` in `prisma.config.ts`, which the CLI uses for migrations while runtime uses the driver adapter. Audit `prisma.config.ts` so migrations do not run through a transaction pooler.
- **Production deploys:** Run `prisma migrate deploy` on Prisma 6 and 7, or `prisma db migrate` on Prisma 8. Never run `prisma db push` (or Prisma 8 `prisma db update`, especially with `--accept-data-loss` or `--delete`) against shared or production databases.
- **Transaction scope by version:** Prisma 6 through 7.3 (and files Prisma's SQL parser cannot parse) run `migration.sql` as one implicit simple-protocol transaction. Prisma 7.4+ executes statements one by one, so a mid-file failure leaves earlier statements applied (recover with `prisma migrate resolve`, and isolate risky DDL in its own file). Prisma 8 `prisma db migrate` runs all pending migrations in one transaction with an advisory lock and no `lock_timeout`: planned `CHECK` and foreign-key constraints scan immediately, and `CREATE INDEX CONCURRENTLY` fails inside it — build concurrent indexes by hand under their planned names first so `db migrate` skips them.
- **Auth CLI models and SQLite rebuilds:** Review models generated by Better Auth or Auth.js for permissive defaults and redundant `index: true` flags. When Prisma alters a SQLite column by copying into a new table, verify the SQL keeps hand-added `CHECK` constraints, triggers, and `STRICT`.
- **Find:** Deploy scripts running `prisma db push` or `prisma db update`, pooled URLs in `prisma.config.ts`, `CREATE INDEX CONCURRENTLY` inside Prisma 8 `migration.ts`, multi-statement risky DDL on Prisma 7.4+, and SQLite table rebuilds dropping hand-added constraints.
- **Clear:** Direct migration URLs in `prisma.config.ts`, versioned `migrate deploy` or `db migrate` deploys, single-statement concurrent index files on Prisma 6 and 7, and pre-built concurrent indexes on Prisma 8.

## 5. Audit datasource settings, pools, timestamps, and column projection `[audit]` `#datasource-pools-and-projection`

Core: `#sql-invariants`, `#temporal-types`, `#protect-secrets-and-columns`, `#pools-errors-and-timeouts`. Check these schema-wide datasource settings, pool options, client extensions, and read projections:

- **Prisma relation mode:** Setting `relationMode = "prisma"` emits no database foreign keys (common on PlanetScale and Vitess), letting raw SQL and other clients leave orphans. Require `@@index` on every relation scalar and report the setting once at the datasource.
- **Multi-file schemas:** Search for `generator` and `datasource` blocks across `prisma/schema/*.prisma` instead of assuming one `schema.prisma`.
- **Timestamps across versions:** Prisma 6 and 7 map `DateTime` to zoneless `timestamp(3)` on Postgres unless declared `@db.Timestamptz(3)`, and to `DATETIME(3)` on MySQL; flag missing `@db.Timestamptz` on new columns in diffs, not legacy tables or intentional local schedules. Prisma 8 maps `DateTime` to `timestamptz(3)` and indexes foreign keys automatically.
- **Pool sizing and timeouts:** Prisma 6 reads `connection_limit` and `pool_timeout` from the database URL. Prisma 7 ignores URL parameters and takes driver-adapter options such as `max` and `connectionTimeoutMillis` on `@prisma/adapter-pg`, which waits forever without a connection timeout. Prisma 8 defaults to a max pool size of 10 and takes `poolOptions`.
- **Client extensions and middleware:** Prisma 6 and 7 `$extends` (which can intercept bulk and raw calls via `$allOperations`) and Prisma 8 `middleware` (`beforeEncode` sees bulk and raw writes) run only on the client that registers them and are not SQL constraints ([modeling-and-primitives.md](../modeling-and-primitives.md#invariants-in-the-schema)).
- **Explicit column projection:** Reads like `findUnique` and `findMany` without `select` pull every column on the model, risking leaks of password hashes, TOTP secrets, or tokens from credential tables.
- **Find:** Missing `@@index` under `relationMode = "prisma"`, new Postgres `DateTime` columns missing `@db.Timestamptz(3)` on Prisma 6 or 7, `@prisma/adapter-pg` without `connectionTimeoutMillis`, invariants enforced only in `$extends` or `middleware`, and `findUnique` or `findMany` without `select` on credential or secret tables.
- **Clear:** Existing legacy `timestamp(3)` tables, intentional local wall-clock schedules paired with an IANA zone, configured adapter or `poolOptions` timeouts, and reads with explicit `select` or `omit` on sensitive models.

## 6. Preserve numeric precision and verify relation loading `[audit]` `#decoding-and-query-shape`

Core: `#lossless-decoding`, `#eliminate-n-plus-one`. Prisma returns exact types on model queries, yet raw queries, driver adapters, and per-row loops still carry precision and round-trip traps:

| Case | Behavior | Fix |
| --- | --- | --- |
| `BigInt` and `Decimal` fields | Returned as `bigint` (`JSON.stringify` throws) and `Decimal.js` (6–7) or `BigNumber` (8) | Serialize as strings in JSON APIs; avoid `Number` coercion and `+` arithmetic (`Decimal + 30` and `BigNumber + 30` concatenate) |
| `$queryRaw` aggregates (6–7) | Postgres `int8` returns `BigInt` and `numeric` returns `Decimal` | Cast in SQL (`::int`, `::float8`) or convert explicitly |
| Prisma 8 raw SQL decoding | Decodes each column as the declared type, so reading `bigint` as `'pg/int4@1'` rounds silently | Match the column's real type (`'pg/int8@1'` for `bigint`) |
| `@prisma/adapter-pg` parsers | Overrides `pg` parsers only for dates, times, `numeric`, money, JSON, and `bytea` | Other types use `pg` globals; `setTypeParser(20, Number)` still rounds `BigInt` |

Verify relation loading strategy before clearing eager loads, and watch for loops issuing per-row queries:

- **Find:** Queries inside `for` loops, `Promise.all`, or GraphQL and tRPC resolvers calling `prisma.` or `db.` once per row, raw aggregates treated as JS numbers, and Prisma 8 raw queries reading `bigint` as `'pg/int4@1'`.
- **Clear:** Plain `include` after verifying the relation load strategy (Prisma 6 and 7 load via `WHERE fk IN (...)` or joins under `relationLoadStrategy`; Prisma 8 loads in one statement), and raw queries using matching codecs or explicit SQL casts.
