# Knex extension pack

*Verified: 2027-01-01 (Knex 3.1 to 3.3; Postgres, MySQL, and SQLite)*

Raw SQL, transaction, filter, migration, and pooling checks for Knex.

## 1. Bind raw SQL values with `?` and allowlist `??` identifiers `[audit]` `#raw-sql-and-identifiers`

Core: `#parameterize-raw-sql`. Concatenated strings and template literals passed to `knex.raw` splice straight into SQL. Bind values with `?`, and bind dynamic identifiers with `??` from a fixed allowlist:

```ts
const SORTS = { created: "created_at", title: "title" } as const;
const col = SORTS[sort] ?? "created_at";

const rows = await knex("docs")
  .whereRaw("email = ?", [email])
  .orderByRaw("?? desc", [col]);
```

Even though `??` quotes identifiers safely, passing an unvalidated request column lets callers sort or probe any column on the table:

- **Find:** Calls to `knex.raw(`, `.whereRaw(`, or `.orderByRaw(` with a template literal or `+`, and unvalidated request fields passed into `??`.
- **Clear:** Parameterized `?` bindings, constant SQL fragments, and `??` identifiers resolved through a fixed allowlist or `switch`.

## 2. Keep every transactional query on `trx` and avoid manual commits `[audit]` `#transactions-and-bookshelf`

Core: `#single-transaction-handle`, `#guarded-writes`. Route every query inside a Knex transaction callback through `trx("table")` or `.transacting(trx)`:

- **Outer-handle leaks:** Calling the outer `knex("table")` inside `trx` runs on another pooled connection outside the transaction and can deadlock against locks `trx` holds.
- **Promise vs. manual commit:** When the callback returns a promise, let Knex commit or roll back automatically; mixing a returned promise with a manual `trx.commit()` or `trx.rollback()` causes double-completion bugs.
- **Bookshelf transactions:** Pass `{ transacting: trx }` on every model call. Avoid `edit` or `save` on a shared parent row (like a membership tier) inside a per-user transaction — `edit` locks the parent `FOR UPDATE` even when unchanged, serializing every user behind it (especially beside external API calls).
- **Find:** Outer `knex(` or `db(` calls inside a `trx` callback, manual `trx.commit()` inside an `async` callback, and Bookshelf calls missing `transacting` or calling `edit` on shared parent rows.
- **Clear:** Statements routed through `trx` or `.transacting(trx)`, promise-managed commits without manual `trx.commit()`, and read-only lookups on shared parents.

## 3. Guard stripped filter objects, `null` scopes, and outer ORMs `[audit]` `#missing-filter-values`

Core: `#missing-filter-values`. Knex 2 and 3 throw on an `undefined` binding, yet four patterns still slip past that check:

- **Stripped filter objects:** Helpers that drop `undefined` keys before `.where(filters)` leave `.where({})` with no `WHERE` clause on updates or deletes.
- **Explicit `null`:** Calling `.where(col, null)` compiles to `IS NULL`, so a `null` tenant scope matches unowned rows.
- **Partial updates:** Calling `.update({ col: undefined })` drops that column instead of throwing.
- **Outer ORMs:** Layers over Knex — including MikroORM (`ignoreUndefinedInQuery`), Objection, and Bookshelf helpers — can rewrite filters before Knex sees them; audit that outer layer's settings too.
- **Find:** Object-cleaning helpers feeding `.where(filters)` on `.update()` or `.delete()`, nullable tenant ids passed to `.where(col, val)`, and outer ORM filter builders stripping undefined keys.
- **Clear:** Required scoping predicates passed as validated non-null values outside optional filter objects, and explicit guards rejecting empty filter objects before writes.

## 4. Verify migration batching, MySQL `ALTER` splits, and custom runners `[audit]` `#migrations-and-runners`

Core: `#review-pending-ddl`, `#non-blocking-ddl`, `#versioned-migrations`. Verify both Knex's transaction mode and whether a custom runner sits on top ([migrations-and-ddl.md](../migrations-and-ddl.md#how-each-tool-runs-migrations)):

- **Transaction batching:** Running `knex.migrate.latest()` wraps all pending migrations in one transaction by default. If any file sets `export const config = { transaction: false }` (or `exports.config`), the whole batch switches to one transaction per file.
- **Concurrent indexes:** Opt a Postgres `CREATE INDEX CONCURRENTLY` file out with `config.transaction = false`. Keep it to one statement and drop any `INVALID` index before rebuilding so re-runs stay safe.
- **Separate MySQL `ALTER` statements:** MySQL commits implicitly before and after every DDL statement, and Knex schema builders emit separate `ALTER TABLE` statements for column additions and their indexes or foreign keys ([dialect/mysql.md](../dialect/mysql.md)). A rerun guard checking only whether the column exists skips adding the index after a partial failure — combine related column and index changes into one `knex.schema.raw("ALTER TABLE ...")` statement or guard each object individually.
- **Locks and alternate runners:** Knex's lock table blocks concurrent deploys. Runners built on Knex can differ — for example, Ghost's `knex-migrator` runs without a transaction by default and reverts failures via `down()`, so read the runner before judging transaction scope.
- **Find:** Postgres `CREATE INDEX CONCURRENTLY` without `config.transaction = false`, MySQL schema-builder migrations pairing column additions with `.index()` or `.references()` behind a column-only existence guard, and assumptions about Knex's batching when a wrapper runner executes migrations.
- **Clear:** Single-statement concurrent index files with `config.transaction = false`, combined raw `ALTER TABLE` statements or per-object guards on MySQL, and custom runners inspected directly.

## 5. Configure `tarn` pool limits and acquire timeouts `[audit]` `#pools-and-timeouts`

Core: `#pools-errors-and-timeouts`. Knex pools connections with `tarn` and handles driver errors internally, yet pool bounds and timeouts still need explicit settings:

- **Pool sizing and timeouts:** Apply the `pg.Pool` sizing, timeout, and TLS guidance in [driver/pg.md](../driver/pg.md) to Knex's `pool` (`min`, `max`, `acquireTimeoutMillis`, `idleTimeoutMillis`) and top-level `acquireConnectionTimeout` options.
- **Find:** Knex configs missing `pool.max`, `acquireConnectionTimeout`, or server-side statement timeouts, and `ssl: { rejectUnauthorized: false }` outside local config.
- **Clear:** Bounded `pool` and `acquireConnectionTimeout` settings matched to database and pooler limits, with TLS verification enabled.
