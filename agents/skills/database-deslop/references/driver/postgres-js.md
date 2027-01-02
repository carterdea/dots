# `postgres.js` extension pack

*Verified: 2027-01-01 (`postgres` 3.x and 4.2)*

Raw SQL, transaction, decoding, and pooler checks for postgres.js.

## 1. Parameterize raw SQL and scope transactions cleanly `[audit]` `#raw-sql-and-transactions`

Core: `#parameterize-raw-sql`, `#single-transaction-handle`, `#protect-secrets-and-columns`. Tagged templates bind values as parameters, whereas `sql.unsafe()` splices raw text into SQL. Inside a transaction callback, route every query through the transaction handle, project explicit columns, and scope settings locally:

```ts
await sql.begin(async (tx) => {
  await tx`set local statement_timeout = '5s'`;
  const [user] = await tx`
    select id, email from users where id = ${id}
  `;
  await tx`
    insert into orders (user_id, total_cents)
    values (${user.id}, ${total})
  `;
  // Bad: sql`...` here runs outside the transaction
});
```

Keep reserved direct connections free of leaked session state:

- **Reserved connections:** Prefer `SET LOCAL` inside `sql.begin()` so Postgres resets session settings on commit or rollback automatically. On a direct `sql.reserve()` connection that runs session-level `SET`, never swallow a `RESET` error and call `reserved.release()` — discard a connection whose session state fails to reset so dirty settings never leak into the pool.
- **Explicit column lists:** Project only the columns callers need instead of `select *`, preventing hashes, secrets, or tokens from leaking into responses.
- **Find:** Calls to `sql.unsafe(` with interpolated strings, the outer `sql` handle inside `sql.begin`, `select *` queries on sensitive tables, and `.catch(() => {})` before `reserved.release()` after session `SET`.
- **Clear:** Tagged template queries using `tx` inside `sql.begin()`, explicit column lists, and `sql.unsafe(` taking constant SQL with a separate parameter array.

## 2. Decode 64-bit integers, timestamps, and array types safely `[audit]` `#postgres-js-decoding`

Core: `#lossless-decoding`, `#temporal-types`. Verify how raw `postgres.js` decodes wide numbers, zoneless timestamps, and arrays:

- **64-bit integers and decimals:** Like `pg`, raw `postgres.js` returns `int8` and `numeric` as strings unless custom `types` are registered; parse bounded counts explicitly and keep 64-bit ids and decimals exact.
- **Zoneless timestamps:** Raw `postgres.js` parses `timestamp` (OID 1114) in the process's local time zone, while Drizzle parses it as UTC, so raw queries and ORM reads on the same column can disagree.
- **Disabled type fetches:** Setting `fetch_types: false` skips the startup type lookup (sometimes used behind poolers) and strips array element types, so an array parameter like `where id = any(${ids})` can fail with `22P02` unless cast explicitly (`${ids}::bigint[]`).
- **Find:** Unchecked `as number` casts on `int8` or `numeric` results, raw `timestamp` reads mixed with Drizzle, and `fetch_types: false` alongside uncast array parameters.
- **Clear:** Explicit `timestamptz` columns, explicit `::bigint[]` or `::text[]` casts when `fetch_types: false` is set, and verified custom `types` parsers.

## 3. Match prepared statements and startup settings to the pooler `[audit]` `#pooler-and-lifetimes`

Core: `#pools-errors-and-timeouts`. Align client prepared-statement, startup-parameter, and connection-lifetime options with the pooler in front of Postgres:

- **Prepared statements:** Protocol-level prepared statements are enabled by default (`prepare: true`). Set `prepare: false` behind PgBouncer in transaction mode without prepared-statement support ([platform/pgbouncer.md](../platform/pgbouncer.md)), while keeping the default `prepare: true` on Cloudflare Hyperdrive, which supports named prepared statements natively ([platform/cloudflare.md](../platform/cloudflare.md)).
- **Startup settings:** Passing `connection: { TimeZone: "UTC", statement_timeout: 10000, idle_in_transaction_session_timeout: 30000 }` sends startup parameters that PgBouncer rejects unless listed in `ignore_startup_parameters` (which silently drops them); use `SET LOCAL` per transaction behind poolers instead.
- **Failover recycling:** Set `idle_timeout` and `max_lifetime` so pooled connections cycle cleanly after primary failovers.
- **Find:** Calls to `postgres(` omitting `prepare: false` on port `6543` or PgBouncer before 1.21, startup `statement_timeout` inside `connection:` on pooled URLs, and long-running services omitting `max_lifetime`.
- **Clear:** Default `prepare: true` on Hyperdrive or PgBouncer 1.24+ with `max_prepared_statements > 0`, and direct connections using `connection:` startup timeouts.
