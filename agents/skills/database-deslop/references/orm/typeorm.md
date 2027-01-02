# TypeORM extension pack

*Verified: 2027-01-01 (TypeORM 0.3.31, 1.0, and 1.1; Postgres, MySQL, and SQLite)*

Schema sync, optimistic locking, filter behavior, query builder, migration, and pooling checks for TypeORM.

## 1. Disable `synchronize: true` outside local dev and tests `[audit]` `#disable-synchronize`

Core: `#versioned-migrations`. With `synchronize: true`, TypeORM alters the live schema on every boot, dropping columns and taking blocking locks. Keep it disabled everywhere except local dev and tests, and watch for inverted environment checks:

```ts
// Bad: enables synchronize in staging or whenever NODE_ENV is unset
export const db = new DataSource({
  type: "postgres",
  synchronize: process.env.NODE_ENV !== "production",
});
```

- **Find:** `synchronize: true` or inverted checks like `NODE_ENV !== "production"` in `DataSource` options.
- **Clear:** `synchronize: false` (or omitted), or `synchronize: true` strictly gated inside test-only factories.

## 2. Check `@VersionColumn` in the `UPDATE` predicate `[audit]` `#version-column-guards`

Core: `#guarded-writes`. Although `@VersionColumn()` increments the column on `.save()`, TypeORM's `UPDATE` filters by primary key alone and omits the prior version check. Put the version guard in the update and treat any affected count other than 1 as a conflict:

```ts
const res = await manager
  .createQueryBuilder()
  .update(Account)
  .set({ balanceCents: nextBalance, version: () => "version + 1" })
  .where("id = :id AND tenant_id = :tenantId AND version = :version", {
    id,
    tenantId,
    version: current.version,
  })
  .execute();
if (res.affected !== 1) throw new ConflictError("stale version");
```

- **Find:** Entities carrying `@VersionColumn()` updated through `.save()` without an explicit version guard or row lock.
- **Clear:** Conditional `QueryBuilder` updates checking `version = :version` and asserting `res.affected === 1`.

## 3. Enforce `invalidWhereValuesBehavior` by TypeORM major version `[audit]` `#invalid-where-values`

Core: `#missing-filter-values`. On TypeORM 0.3.x, plain-object find options silently ignore `undefined` (and `null` in some paths) unless the `DataSource` opts into throwing:

```ts
// TypeORM 0.3.31+: opt into throwing (default on TypeORM 1.0+)
export const db = new DataSource({
  type: "postgres",
  invalidWhereValuesBehavior: { undefined: "throw", null: "throw" },
});
```

Check the installed major version and query style before flagging an omitted option:

- **TypeORM 0.3.x behavior:** Calling `findOneBy({ id: undefined })` returns the first row in the table, and `findBy({ tenantId: undefined })` returns every tenant's rows unless `invalidWhereValuesBehavior` is set to throw (available from 0.3.31).
- **TypeORM 1.0 and 1.1 defaults:** Version 1.0 and later default `invalidWhereValuesBehavior` to `"throw"`, so check the installed major version and any explicit `"ignore"` overrides before flagging a missing option on 1.0 or 1.1 configs.
- **Query builders:** Filters built with `QueryBuilder` are unaffected by `invalidWhereValuesBehavior`, so validate optional inputs before attaching predicates there too.
- **Find:** TypeORM 0.3.x `DataSource` configs missing `invalidWhereValuesBehavior`, explicit `"ignore"` overrides on TypeORM 1.0 or 1.1, and optional inputs passed to `findOneBy(` or `findBy(`.
- **Clear:** TypeORM 1.0+ with no `"ignore"` override, or TypeORM 0.3.31+ setting `invalidWhereValuesBehavior: { undefined: "throw", null: "throw" }` on every `DataSource` (check once and mark `#missing-filter-values` enforced for find options).

## 4. Parameterize `QueryBuilder` strings and keep parameter names unique `[audit]` `#query-builder-sql`

Core: `#parameterize-raw-sql`. String arguments to `QueryBuilder` methods are interpolated directly as SQL fragments, and parameter names are scoped to the whole query:

- **SQL fragment interpolation:** Passing concatenated or request-derived strings to `.where("email = '" + email + "'")`, `.orderBy(req.query.sort)`, or `.addSelect(userExpr)` splices input straight into SQL.
- **Shared parameter names:** Reusing `:s` across `.where("status = :s", { s: "open" }).andWhere("priority = :s", { s: "high" })` binds `"high"` in both places.
- **Find:** Concatenated or request-derived strings in `.where(`, `.andWhere(`, `.orderBy(`, or `.addSelect(`, and duplicate `:param` keys across chained clauses.
- **Clear:** Constant SQL fragments with bound parameter objects, allowlisted sort/select identifiers, and distinct parameter names per clause.

## 5. Route transactions through `manager`, set migration modes, and match upsert indexes `[audit]` `#transactions-migrations-upserts`

Core: `#single-transaction-handle`, `#non-blocking-ddl`, `#safe-upserts`. Check the transaction handle, migration transaction mode, and Postgres upsert index target together:

- **Transaction manager:** Inside `dataSource.transaction(async (manager) => ...)`, call `manager.getRepository(...)`. Repositories from `dataSource.getRepository(...)` or outer dependency injection run outside the transaction.
- **Migration modes:** The `migrationsTransactionMode` option defaults to `"all"`, wrapping all pending migrations in one transaction and throwing `ForbiddenTransactionModeOverrideError` if a class sets `public transaction = false`. Set `"each"` or `"none"` for `CREATE INDEX CONCURRENTLY`, and inspect any custom upgrade command before judging transaction scope ([migrations-and-ddl.md](../migrations-and-ddl.md#how-each-tool-runs-migrations)).
- **Upsert targets and Postgres partial indexes:** Calling `repository.upsert(..., { conflictPaths })` without `indexPredicate` requires a non-partial unique index on those exact columns. On Postgres, TypeORM's `.upsert()` supports `indexPredicate` for partial unique indexes, so don't demand a full index when `indexPredicate` matches the partial index.
- **Find:** `dataSource.getRepository(` or injected repositories inside `transaction(`, `public transaction = false` under default `migrationsTransactionMode: "all"`, and `.upsert(` calls whose `conflictPaths` lack a matching unique index or `indexPredicate`.
- **Clear:** Transactional writes routed through `manager`, `migrationsTransactionMode` set to `"each"` or `"none"` for concurrent indexes, and Postgres `.upsert()` calls whose `indexPredicate` matches the partial unique index.

## 6. Inspect `extra` pool timeouts and load sibling relations with `query` `[audit]` `#pools-and-relation-loading`

Core: `#pools-errors-and-timeouts`, `#accurate-joins-and-aggregates`. TypeORM forwards pool settings to `pg` across two places, so inspect `extra` before flagging missing timeouts:

| TypeORM `DataSource` option | Maps to `pg` |
| --- | --- |
| `poolSize` | `max` |
| `connectTimeoutMS` | `connectionTimeoutMillis` |
| `extra` | `statement_timeout`, `query_timeout`, `idle_in_transaction_session_timeout` |

By default, `find({ relations: ["items", "payments"] })` uses `relationLoadStrategy: "join"`, producing a Cartesian product across sibling to-many collections. Switch to `relationLoadStrategy: "query"` or split the queries.

- **Find:** Missing pool timeouts in both top-level options and `extra`, and `find({ relations: [...] })` loading two or more sibling to-many relations under default `"join"`.
- **Clear:** Timeouts configured in `extra` alongside `poolSize` and `connectTimeoutMS`, and sibling to-many loads using `relationLoadStrategy: "query"` or separate queries.
