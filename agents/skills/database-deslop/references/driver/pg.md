# `pg` extension pack

*Verified: 2027-01-01 (`pg` 8.23 and `@neondatabase/serverless`)*

Decoding, transaction, timeout, and pool checks for node-postgres and the Neon serverless driver.

## 1. Decode 64-bit numbers, decimals, dates, and cursors losslessly `[audit]` `#lossless-pg-decoding`

Core: `#lossless-decoding`, `#temporal-types`. Raw `pg` results use global type parsers by default, while ORMs that pass per-query parsers override only the types they map:

| Postgres type | Default `pg` behavior | Safe fix |
| --- | --- | --- |
| `int8` (OID 20), `numeric` (OID 1700), `count(*)` | Returned as strings (`res.rows as { count: number }[]` gives `"42" + 1 === "421"`) | Use `Number()` for bounded counts, `BigInt()` or strings for 64-bit ids, and integer cents or decimal strings for money |
| `numeric[]` (OID 1231) | Parsed with `parseFloat`, losing decimal precision | Cast elements to `text[]` in SQL or register a custom array parser |
| `DATE` (OID 1082) | Parsed into local midnight (`'2026-03-01'` shifts to `'2026-02-28T15:00:00.000Z'` in `Asia/Tokyo`) | Pin ISO `DateStyle` with `setTypeParser(1082, (v) => v)`, or format dates with `to_char(col, 'YYYY-MM-DD')` |
| `timestamptz` (OID 1184) | Truncated to milliseconds by `Date`, causing keyset cursors to skip rows sharing a millisecond | Return cursor timestamps as `created_at::text` and pass that string back |

Because `date::text` and raw wire text follow the session `DateStyle`, pin ISO `DateStyle` when registering a passthrough `DATE` parser or format explicitly with `to_char(...)`. Return keyset cursor timestamps as text:

```ts
import pg from "pg";

// Pin DateStyle = 'ISO' so DATE stays 'YYYY-MM-DD'
pg.types.setTypeParser(1082, (val) => val);

// Keep microsecond precision for descending keyset cursors
const { rows } = await pool.query(
  `select id, created_at::text as cursor_ts from posts
   where (created_at, id) < ($1::timestamptz, $2::bigint)
   order by created_at desc, id desc limit 20`,
  [cursorTs, cursorId],
);
```

- **Find:** Type assertions like `res.rows as {`, global `setTypeParser(` overrides, `date::text` without pinned ISO `DateStyle`, and `new Date(` values fed back into keyset cursors.
- **Clear:** Explicit `Number()` on bounded counts, `to_char(col, 'YYYY-MM-DD')` or ISO-pinned `setTypeParser(1082, (v) => v)`, and text-encoded keyset cursor timestamps.

## 2. Keep multi-statement transactions on one checked-out client `[audit]` `#single-client-transactions`

Core: `#single-transaction-handle`. Calling `pool.query(...)` does not guarantee consecutive queries run on either the same or different backend connections, so sending `BEGIN` and `INSERT` through the pool breaks atomicity and leaks an idle transaction. Check out one client and release it in a finally block:

```ts
const client = await pool.connect();
let failed = false;
try {
  await client.query("begin");
  await client.query(
    "insert into orders (total_cents) values ($1)",
    [total],
  );
  await client.query("commit");
} catch (err) {
  failed = true;
  await client.query("rollback").catch(() => {});
  throw err;
} finally {
  // Pass true on failure so the pool discards a broken client
  client.release(failed);
}
```

Check these client-checkout and serverless-driver boundaries:

- **Nested checkouts:** Pass the caller's client down rather than calling `pool.connect()` inside a helper; needing two connections per request deadlocks small pools without `connectionTimeoutMillis`.
- **Transaction poolers:** Reserving a client with `pool.connect()` behind PgBouncer in transaction mode does not pin the Postgres server connection between transactions ([platform/pgbouncer.md](../platform/pgbouncer.md)).
- **Neon HTTP driver:** Calling `neon(...)` from `@neondatabase/serverless` runs over HTTP with no interactive transactions, so sequential `await`ed writes commit independently. Group non-interactive batches with `sql.transaction([...])` (or Drizzle `db.batch([...])`), or use Neon's WebSocket `Pool` for interactive read-then-write transactions.
- **Find:** Direct `pool.query("BEGIN")` calls, `pool.connect()` without `finally`, nested `pool.connect()` inside helpers, and sequential `neon(...)` writes that belong in one transaction.
- **Clear:** Single-client transactions releasing in `finally`, `sql.transaction([...])` for non-interactive Neon HTTP batches, and Neon WebSocket `Pool` for interactive transactions.

## 3. Bound connection waits, statement runtimes, and lock waits `[audit]` `#pg-timeouts`

Core: `#pools-errors-and-timeouts`. Configure pool waits and server-side timeouts explicitly so stalled queries cannot hold locks or exhaust the pool:

- **Connection wait:** Set `connectionTimeoutMillis`, because the default waits forever when every pooled connection is busy.
- **Server-side timeouts:** Set `statement_timeout` and `idle_in_transaction_session_timeout` on direct connections. Never rely on `query_timeout` alone, because it only rejects the JS promise while Postgres keeps running the query and holding locks; set `query_timeout` slightly longer than `statement_timeout`.
- **PgBouncer startup compatibility:** Passing `statement_timeout` as a `pg.Pool` startup option breaks PgBouncer (refused unless listed in `ignore_startup_parameters`, which silently drops it). Set `SET LOCAL statement_timeout` per transaction behind transaction poolers ([platform/pgbouncer.md](../platform/pgbouncer.md)), or use `ALTER ROLE ... SET` for a role default.
- **Lock waits:** Wrapping `client.query(...)` in `Promise.race([timeout, ...])` leaves the query waiting and queues any `ROLLBACK` behind it; bound lock waits in SQL with `SET LOCAL lock_timeout`.
- **Find:** Pools omitting `connectionTimeoutMillis`, `query_timeout` used without server-side timeouts, `statement_timeout` passed in pool startup options against pooled URLs, and `Promise.race` timeouts around queries.
- **Clear:** Direct pools with `connectionTimeoutMillis`, `statement_timeout`, and `idle_in_transaction_session_timeout`, or pooled connections setting `SET LOCAL statement_timeout` and `SET LOCAL lock_timeout` inside transactions.

## 4. Handle idle pool errors and enforce TLS verification `[audit]` `#pool-errors-and-tls`

Core: `#pools-errors-and-timeouts`. Apply these checks wherever code constructs a `pg.Pool` directly (Knex and ORMs above it manage their own pools, and Sequelize attaches its own `'error'` listener, so map timeouts and TLS to their pool config):

- **Idle socket errors:** Attach `pool.on("error", ...)`, or a server-dropped idle socket crashes Node with an unhandled `'error'` event.
- **TLS verification:** Never ship `ssl: { rejectUnauthorized: false }`, which disables certificate verification against man-in-the-middle attacks.
- **Find:** Direct `new Pool(` or `new pg.Pool(` instances missing `.on("error"`, and `rejectUnauthorized: false` outside local development config.
- **Clear:** Pools managed by an ORM that attaches its own `'error'` listener, and `rejectUnauthorized: false` gated behind an explicit self-signed-cert setting that defaults to off.
