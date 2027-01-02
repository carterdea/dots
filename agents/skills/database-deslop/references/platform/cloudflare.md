# Cloudflare extension pack

*Verified: 2027-01-01 (Cloudflare Workers, Hyperdrive, and D1)*

Connection lifecycle, Hyperdrive caching, D1 batch, and D1 migration checks for Cloudflare Workers.

## 1. Create per-request Hyperdrive clients and keep prepared statements on `[audit]` `#workers-hyperdrive-connections`

Core: `#pools-errors-and-timeouts`. Workers cannot share TCP sockets across requests, so the one-pool-per-process rule does not apply. Create a client inside `fetch()` and close it via `ctx.waitUntil()` in `finally`:

```ts
export default {
  async fetch(request: Request, env: Env, ctx: ExecutionContext) {
    const client = new Client({
      connectionString: env.HYPERDRIVE.connectionString,
    });
    await client.connect();
    try {
      const { rows } = await client.query(
        "select id from users limit 20",
      );
      return Response.json(rows);
    } finally {
      ctx.waitUntil(client.end());
    }
  },
};
```

Check Hyperdrive's prepared-statement and transaction rules:

- **Prepared statements:** Hyperdrive supports Postgres protocol-level named prepared statements natively on `pg` and `postgres.js`. Keep `prepare: true` in `postgres.js` (the default); setting `prepare: false` adds type-discovery round trips that can stall or fail under Hyperdrive's transaction pooling.
- **Short transactions:** Keep open transactions brief, because long-held transactions pin connections in Hyperdrive's upstream pool.
- **Find:** Module-scope `Client` or `Pool` instances shared across Worker requests, missing `ctx.waitUntil(client.end())`, and `prepare: false` on Hyperdrive URLs.
- **Clear:** Clients created per request inside `fetch()` and closed in `ctx.waitUntil()`, and `postgres.js` keeping its default `prepare: true` on Hyperdrive.

## 2. Bypass Hyperdrive query caching on read-after-write paths `[audit]` `#hyperdrive-query-caching`

Core: `#guarded-writes`. Hyperdrive caches non-mutating `SELECT` queries at the edge by default, which can serve stale rows immediately after a write:

- **Read-after-write paths:** Disable Hyperdrive query caching on the binding for transactional reads, post-submit screens, and pre-write checks, or bind a second uncached Hyperdrive connection for those paths.
- **Time-sensitive filters:** Hyperdrive treats `STABLE` functions like `now()` and `current_timestamp` as uncacheable; pass explicit timestamp parameters when caching is intentional.
- **Find:** Post-write reads, account-balance checks, and pre-write guards sharing a cached Hyperdrive binding.
- **Clear:** Dedicated uncached Hyperdrive bindings for read-after-write paths, and cached bindings restricted to read-mostly public or tolerance-bounded data.

## 3. Group atomic D1 writes in `batch()` and guard zero-row dependencies `[audit]` `#d1-batches-and-guards`

Core: `#single-transaction-handle`, `#guarded-writes`. Cloudflare D1 runs over HTTP with no interactive transactions, so sequential `await`ed writes commit independently. Group atomic unconditional writes in `env.DB.batch([...])`, which executes as one implicit transaction in one round trip and rolls back on SQL errors:

```ts
const insertOrder = env.DB.prepare(
  "insert into orders (id, tenant_id) values (?, ?)",
).bind(orderId, tenantId);
const insertItem = env.DB.prepare(
  "insert into order_items (order_id, sku) values (?, ?)",
).bind(orderId, sku);

await env.DB.batch([insertOrder, insertItem]);
```

Account for what `batch()` does and does not roll back:

- **Zero-row batch hazard:** Calling `env.DB.batch([conditionalDebit, postEntry])` rolls back only on SQL errors — if `conditionalDebit` succeeds with zero matched rows, `postEntry` still runs and commits. Enforce dependent preconditions in SQL (such as a constraint or `BEFORE INSERT` trigger raising `ABORT`) rather than relying on a zero-row `UPDATE` to stop later statements.
- **No manual transaction SQL:** D1 rejects raw `BEGIN` and `COMMIT` statements; use `batch()` for atomic multi-statement writes.
- **Find:** Sequential `await env.DB.prepare(...).run()` calls that belong in one transaction, conditional `UPDATE` statements followed by dependent `INSERT`s inside `env.DB.batch(`, and raw `BEGIN`/`COMMIT` SQL sent to D1.
- **Clear:** Unconditional `env.DB.batch([...])` writes, or batches whose dependent writes are enforced by SQL constraints or aborting triggers.

## 4. Avoid destructive parent-table drops in D1 migrations `[audit]` `#d1-foreign-key-rebuilds`

Core: `#review-pending-ddl`, `#on-delete-actions`, `#sql-invariants`. Load [dialect/sqlite.md](../dialect/sqlite.md) alongside this pack for `STRICT` tables, foreign keys, and `INSERT OR REPLACE` rules, and watch D1's parent-rebuild hazard:

- **Foreign-key deferral does not block cascades:** D1 does not allow disabling `PRAGMA foreign_keys` across parent-table rebuilds the way local SQLite does, and `PRAGMA defer_foreign_keys = ON` does **not** suspend `ON DELETE CASCADE`. Dropping a parent table that has cascading children deletes every child row silently while `PRAGMA foreign_key_check` reports zero errors.
- **Safe D1 rebuilds:** Avoid destructive parent `DROP TABLE` rebuilds on D1; prefer additive `ALTER TABLE` changes, or rebuild dependent child tables explicitly in the same migration with row-count preservation assertions.
- **Find:** Pending D1 migrations running `DROP TABLE` on a parent referenced by `ON DELETE CASCADE`, or relying on `PRAGMA foreign_keys = OFF` or `PRAGMA defer_foreign_keys = ON` to protect child rows.
- **Clear:** Additive `ALTER TABLE` migrations on D1, drops on unreferenced leaf tables, or explicit parent-and-child rebuilds verified with row-preservation checks.
