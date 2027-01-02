# Transactions, concurrency, and side effects

Most concurrency bugs come from two individually valid requests interleaving. Load your database's dialect pack ([Postgres](dialect/postgres.md), [MySQL](dialect/mysql.md), or [SQLite](dialect/sqlite.md)) alongside this guide for engine-specific lock modes and isolation behavior.

## Contents

1. [Transaction scope](#transaction-scope)
2. [Guarded writes and checks inside transactions](#guarded-writes-and-checks-inside-transactions)
3. [Atomic JSON updates](#atomic-json-updates)
4. [Set invariants and quotas](#set-invariants-and-quotas)
5. [Find-or-create and upserts](#find-or-create-and-upserts)
6. [Retries and idempotency](#retries-and-idempotency)
7. [Queue claims, retry caps, and fenced leases](#queue-claims-retry-caps-and-fenced-leases)
8. [Side effects](#side-effects)
9. [Chunked bulk writes](#chunked-bulk-writes)
10. [Pools, errors, and timeouts](#pools-errors-and-timeouts)

## Transaction scope

Covers `#single-transaction-handle`. A transaction covers only queries issued on its own handle. Writes on the outer `db` commit independently even when the transaction rolls back:

```ts
await db.transaction(async (tx) => {
  await tx.insert(orders).values(order);
  // Bug: runs on outer db and commits even if tx rolls back
  await db.insert(orderItems).values(items);
});
```

Recurring mistakes in transaction code:

1. **Outer handles:** Queries on `db`, `pool`, `prisma`, or `sql` instead of `tx`, including Prisma's parameterless `$transaction(async () => ...)` (where every write commits immediately on `prisma`).
2. **Nested transactions:** A helper opening its own transaction while its caller already holds one commits independently and checks out a second connection, which can deadlock a small pool. Pass `tx` down (or use a savepoint on the same handle), noting locks stay held until the caller commits.
3. **Unawaited writes:** Calls like `items.forEach(async ...)` and unawaited promises run after `COMMIT` or `ROLLBACK`.
4. **Swallowed Postgres errors:** Catching an error inside a Postgres transaction without a `SAVEPOINT` leaves the transaction aborted (`25P02`) while the handler may still return 200.
5. **Async `better-sqlite3` callbacks:** Throws, rolls back before the first `await`, and leaves later writes committing outside any transaction.
6. **HTTP drivers:** HTTP-only drivers such as Cloudflare D1, Neon HTTP, and `supabase-js` lack interactive transactions, so sequential `await`ed writes commit one at a time. Group atomic writes with `batch()` or `sql.transaction([...])` when no JS logic sits between statements, or use a persistent connection or WebSocket `Pool` for read-then-write transactions ([platform/cloudflare.md](platform/cloudflare.md), [driver/pg.md](driver/pg.md)).
7. **Parallel queries on one handle:** Running `Promise.all([tx.query(a), tx.query(b)])` either errors or serializes on the single connection; `await` in sequence.

- **Find:** `transaction(async (tx` bodies referencing `db.`, `prisma.`, `pool.`, or `.run(pool`; `transaction(async () =>`; helpers calling `transaction(` inside a caller's transaction; and `forEach(async`.
- **Clear:** A verified tripwire rejecting outer handles inside transactions, or a savepoint on the same transaction handle. Reads on the outer handle don't break atomicity, though they take a second connection and a different snapshot.

## Guarded writes and checks inside transactions

Covers `#guarded-writes`. Under Postgres `READ COMMITTED`, values read earlier can change before `UPDATE` runs; only predicates in the update's own `WHERE` re-evaluate against the latest row ([PostgreSQL manual, §13.2.1](https://www.postgresql.org/docs/current/transaction-iso.html#XACT-READ-COMMITTED)).

Put preconditions and positive-amount guards in the `UPDATE` itself, check the affected row count, and **abort dependent writes** whenever a guarded write matches zero rows:

```ts
await db.transaction(async (tx) => {
  const res = await tx.execute(sql`
    update accounts
    set balance_cents = balance_cents - ${amt}
    where id = ${id} and ${amt} > 0 and balance_cents >= ${amt}
    returning id, balance_cents
  `);
  if (res.rowCount !== 1) throw new ConflictError("insufficient funds");
  await tx.insert(ledgerEntries).values({ accountId: id, delta: -amt });
});
```

Check five common write-guard failures:

- **Zero-matched batch writes:** A `batch([conditionalDebit, postEntry])` on D1 or libSQL rolls back only on SQL errors — a successful conditional `UPDATE` matching 0 rows still executes and commits `postEntry`. On interactive drivers throw before the second write; on batch-only paths enforce the dependency in SQL (a trigger or constraint that aborts the batch).
- **Multi-match `UPDATE ... FROM`:** On Postgres and SQLite, `UPDATE stock t SET units = t.units - s.qty FROM sale s WHERE t.sku = s.sku` applies only **one arbitrary** matching source row when multiple sales match a SKU. Aggregate the source (`SELECT sku, SUM(qty) AS qty FROM sale GROUP BY sku`) before joining so each target matches at most one source row.
- **Row locks and parent FK contention:** When computing the next state requires a lock, prefer `SELECT ... FOR NO KEY UPDATE` over `FOR UPDATE` on Postgres parents (`users`, `accounts`, `orgs`) whenever key columns don't change so concurrent child FK inserts aren't blocked ([dialect/postgres.md](dialect/postgres.md)). For full-row ORM saves, guard with an optimistic version check (TypeORM's `@VersionColumn` doesn't check the old version on `.save()`).
- **One-time credentials and deferred deletes:** Consume reset links, invites, backup codes, and TOTP steps conditionally (`WHERE token_hash = $1 AND used_at IS NULL AND expires_at > now() RETURNING user_id`) and require a returned row. Never delete a spent code in `waitUntil`, `after()`, or a background task.
- **Checks inside the transaction & symmetric locking:** Pass `tx` into `assert*`/`can*` helpers under the writers' lock instead of hoisting checks above `transaction()` (an earlier check doesn't freeze ownership or permissions). Every writer to guarded state must take the same lock. Route read-after-write queries and pre-write checks to the primary rather than a read replica.
- **Find:** Reading `status`, `balance`, `count`, or `version` then writing unguarded; batch statements pairing a conditional update with an unconditional insert; ungrouped `UPDATE ... FROM`; `waitUntil`/`after` deleting tokens; and `assert*`/`check*`/`can*` helpers called before `transaction(` or on the outer client.
- **Clear:** Writes whose `WHERE` carries the precondition AND whose zero-row count aborts dependent writes, `UPDATE ... FROM` backed by a unique key on the source join, and checks backed by a schema constraint the write itself triggers.

## Atomic JSON updates

Covers `#atomic-json-updates`. Loading a row's JSON object into JavaScript, mutating one property, and writing the entire blob back loses concurrent updates to sibling keys (`locale`, `emailDigest`) even inside a transaction.

Update only the targeted path in SQL:

```sql
-- Postgres: atomic path update
update users
set preferences = jsonb_set(
  coalesce(preferences, '{}'::jsonb), '{theme}', to_jsonb($1::text), true
)
where id = $2;

-- MySQL:  JSON_SET(COALESCE(preferences, JSON_OBJECT()), '$.theme', ?)
-- SQLite: json_set(coalesce(preferences, '{}'), '$.theme', ?)
```

For `PATCH` objects setting several shallow keys at once, use `preferences || $1::jsonb` (Postgres) or one `JSON_SET`/`json_set` call with several paths (MySQL, SQLite), validating allowed keys first. Pass object, array, boolean, and null values as JSON: `CAST(? AS JSON)` on MySQL, `json(?)` on SQLite. `JSON_MERGE_PATCH` and `json_patch` are not equivalents: they merge nested objects and treat `null` as "delete this key", so use them only when the API promises RFC 7396 merging. For array appends on MySQL, use `JSON_ARRAY_APPEND`.

- **Find:** Reading a JSON/JSONB column, spreading or mutating one property in JS, and updating the whole column without a version guard or row lock.
- **Clear:** Atomic SQL path/patch updates, full replacements guarded by an optimistic `WHERE version = $v` check or row lock, and single-writer tables.

## Set invariants and quotas

Covers `#set-invariants-and-quotas`. Invariants like "no overlapping bookings" or "at most N per hour" span a set of rows, so an unlocked `COUNT(*)` followed by `INSERT` races. Match the lock to your isolation level and engine:

```sql
-- Postgres READ COMMITTED: acquire advisory lock in its own statement
begin;
select pg_advisory_xact_lock(hashtext('inbox:' || $1));
insert into inbox_tasks (workspace_id, payload)
select $1, $2
where (
  select count(*) from inbox_tasks
  where workspace_id = $1 and created_at > now() - interval '1 hour'
) < 100
returning id;
commit;
```

- **State the required isolation:** `pg_advisory_xact_lock` requires all writers to take the same key, `READ COMMITTED`, and a **separate statement after** acquiring the lock (it works behind transaction poolers: [platform/pgbouncer.md](platform/pgbouncer.md)). Under `REPEATABLE READ` (Postgres or InnoDB), use an atomic guarded counter row (`UPDATE quotas SET used = used + 1 WHERE scope = $1 AND used < $2 RETURNING used`), or on InnoDB lock the parent row `FOR UPDATE` before any earlier consistent read ([dialect/mysql.md](dialect/mysql.md)).
- **Non-overlapping ranges and distributed locks:** Use a Postgres exclusion constraint (`EXCLUDE USING GIST`) for intervals ([dialect/postgres.md](dialect/postgres.md)). A Redis lock (`SET NX PX` / Redlock) can expire while a slow worker still writes ([Kleppmann, "How to do distributed locking"](https://martin.kleppmann.com/2016/02/08/how-to-do-distributed-locking.html)) — back it with a SQL constraint, unique idempotency key, or fencing token.
- **Find:** `count(` or `.length` checked against a cap before an unlocked insert, `pg_advisory_xact_lock` inside `REPEATABLE READ`, and insert-then-count in one MySQL transaction.
- **Clear:** Exclusion constraints, unique indexes, guarded counter rows (`WHERE used < cap`), and verified all-writer advisory locks in `READ COMMITTED`.

## Find-or-create and upserts

Covers `#safe-upserts`. Every `findOrCreate`, `connectOrCreate`, `upsert`, and check-then-insert dedupe requires a `UNIQUE` constraint — a plain index lets concurrent requests both pass the check and double-insert.

Verify four upsert failure modes:

- **Authorize which row a conflict can match:** Uniqueness stops duplicates, not cross-tenant overwrites. On a table with multiple unique keys (for example, `UNIQUE (alias)` beside `tenant_id`), MySQL `ON DUPLICATE KEY UPDATE` or an untargeted upsert can match another tenant's row and overwrite it. Enumerate **all** unique keys on the table, scope natural unique keys to `(tenant_id, alias)`, and never reassign the owner column in the conflict branch.
- **Guard against stale overwrites and no-op churn:** On sync pipelines and webhooks, unconditional `DO UPDATE` overwrites newer state with out-of-order snapshots, rewrites unchanged rows (causing dead tuples, WAL spikes, and bogus `updated_at` bumps), and burns a sequence value on every conflict:

```sql
-- Postgres: reject stale snapshots and skip no-op rewrites
insert into subscriptions (external_id, status, source_updated_at)
values ($1, $2, $3)
on conflict (external_id) do update
  set status = excluded.status,
      source_updated_at = excluded.source_updated_at
where subscriptions.source_updated_at < excluded.source_updated_at
   or (subscriptions.source_updated_at = excluded.source_updated_at
       and subscriptions.status is distinct from excluded.status);
```

- **Correlate bulk `RETURNING` by identity, not position:** `ON CONFLICT DO NOTHING RETURNING id` omits skipped rows (and SQLite makes no order guarantee), so zipping returned ids to input array offsets attaches children to the wrong parent. Return the full conflict key (`RETURNING ref, id`), deduplicate inputs before joining `RETURNING` back to them, and avoid blanket `INSERT OR REPLACE`, `REPLACE INTO` (which fire `ON DELETE CASCADE`), or `INSERT IGNORE` (which silently drops `CHECK` errors on SQLite and coerces invalid enums on MySQL).
- **Webhook dedupe crash window:** Inserting a `webhook_events (workspace_id, message_id)` row with `ON CONFLICT DO NOTHING RETURNING id` is safe **only inside the same transaction** as the database effect — never commit the dedupe row before running external side effects (see `#fenced-queue-leases` and `#post-commit-side-effects`).
- **Find:** `findFirst`/`select ... limit 1` followed by `create`/`insert` without a `UNIQUE` index in schema or migrations; upserts on multi-unique-key tenant tables; unguarded sync `DO UPDATE`; zipping `ON CONFLICT DO NOTHING RETURNING` by array index; and `INSERT OR REPLACE`, `REPLACE INTO`, or `INSERT IGNORE`.
- **Clear:** Unique indexes declared in raw SQL migrations (plain indexes don't count), upserts scoped to one tenant-bound unique key, and `DO UPDATE` guarded by version/source timestamp and `IS DISTINCT FROM`.

## Retries and idempotency

Covers `#safe-retries-and-idempotency`. Retry whole transactions with bounded backoff and jitter — never a single statement inside an aborted transaction, and never retry an unknown commit outcome without an idempotency key:

| Failure | Retry? |
| --- | --- |
| `40001` serialization failure, `40P01` deadlock (PG), `1213` (MySQL), `SQLITE_BUSY_SNAPSHOT` (517) | Yes: whole transaction rolled back |
| Connection lost before `COMMIT` (and no autocommit write, implicit DDL commit, or external effect) | Yes: nothing committed |
| Connection lost during `COMMIT` (unknown outcome) | Only behind an idempotency key committed with the effect |
| `23505`, `23503`, `23514` integrity violations | No |

Distinguish a genuine retry from a different request reusing the same idempotency key. Commit the key, a canonical request fingerprint, and the stored receipt in the **same transaction** as the effect ([Brandur Leach, "Implementing Stripe-like Idempotency Keys in Postgres"](https://brandur.org/idempotency-keys)):

```ts
await db.transaction(async (tx) => {
  const claimed = await insertClaim(tx, tenantId, key, payloadHash);
  if (!claimed) {
    const existing = await loadClaim(tx, tenantId, key);
    if (!existing || existing.payloadHash !== payloadHash) {
      throw new ConflictError("idempotency key payload mismatch");
    }
    return existing.receipt;
  }
  const receipt = await applyCharge(tx, input);
  await saveReceiptAndOutbox(tx, tenantId, key, receipt);
  return receipt;
});
```

- **Multi-row lock order:** Lock multiple rows in a fixed order (`ORDER BY id FOR UPDATE`) so opposing transfers don't deadlock ([PostgreSQL manual, §13.3.4](https://www.postgresql.org/docs/current/explicit-locking.html#LOCKING-DEADLOCKS)). Acquire multiple Redis or advisory keys in sorted order and release every key on every failure path.
- **Find:** Catch-all retry wrappers (`p-retry`) around transactions, idempotency records stored after the effect commits, and replay branches returning `{ ok: true }` without checking payload equivalence or returning the original receipt.
- **Clear:** Retrying read-only queries, immutable events with no response contract whose dedupe key uniquely determines the payload, and single statements idempotent by construction.

## Queue claims, retry caps, and fenced leases

Covers `#fenced-queue-leases`. Claim a job atomically in one statement with a lease and a `max_attempts` bound so crashed workers' jobs are reclaimed without turning a crashing poison-pill job into an infinite loop:

```sql
-- Postgres: claim one queued or lease-expired job below max_attempts
with next_job as (
  select id from jobs
  where attempts < max_attempts
    and (
      (status = 'queued' and run_at <= now())
      or (status = 'running' and locked_until <= now())
    )
  order by run_at, id
  for update skip locked
  limit 1
)
update jobs j
set status = 'running',
    started_at = now(),
    locked_until = now() + interval '5 minutes',
    attempts = attempts + 1
from next_job
where j.id = next_job.id
returning j.id, j.kind, j.payload, j.idempotency_key, j.attempts;
```

Fence **both** the business write (rolling back the transaction if ownership was lost) and the completion/reschedule update on `(id, status, attempts)`:

```sql
update jobs
set status = 'done', finished_at = now()
where id = $1
  and status = 'running'
  and attempts = $2;
```

Check these durability details across SQL queues, webhooks, and crons:

- **Poison-pill sweep and backoff:** Sweep expired rows with `status = 'running' AND locked_until <= now() AND attempts >= max_attempts` to an alerted terminal `dead` state, and add exponential backoff on scheduled retries. Never delete a job before its work commits — a deleted job has no lease to reclaim on crash.
- **Clock consistency and external keys:** Use one clock source (database `now()` everywhere, not mixed with app `new Date()`), and key external API calls on a stable operation idempotency key rather than `attempts`.
- **FK side effects on lease columns:** Never put `ON DELETE SET NULL` or `CASCADE` on a column a claim, lease, or stale-reset inspects.
- **Non-SQL queues and crons:** Use Redis Streams consumer groups with `XACK` (not `XRANGE` + `XDEL`), set deduplication ids on hosted queues like QStash, and guard crons that can outrun their schedule with a lock released in `finally` or idempotent items.
- **Find:** Claims with no `max_attempts` cap or DLQ, deleting jobs before work finishes, `select ... where status = 'pending'` followed by a separate update, unfenced `update jobs set status = ... where id = $1`, business writes outside the fenced tx, leases shorter than worst-case runtime, and unguarded crons.
- **Clear:** Single-statement leased claims with `max_attempts`, fenced business/completion writes, and queue libraries audited at their lockfile-pinned version.

## Side effects

Covers `#post-commit-side-effects`. Keep external HTTP calls (Stripe, email, LLMs) out of database transactions — they hold connections and row locks across network latency, and can't roll back if the transaction aborts. Never send webhooks or emails before the write they announce commits:

```ts
// Bad: webhook fires even if the update fails or loses a race
await sendCancelWebhooks(booking);
await prisma.booking.update({
  where: { id },
  data: { status: "CANCELLED" },
});
```

Handle post-commit work safely:

- **After-commit calls and outbox:** Commit first, then run external calls with a stable operation idempotency key (defer Next.js `after()` and queue enqueues until after commit). Use a [transactional outbox](https://microservices.io/patterns/data/transactional-outbox.html) when crash safety matters.
- **Non-overlapping calls:** For bounded external calls that must not overlap (like OAuth refresh-token rotation), hold a row or advisory lock across that single timed call and recheck state after acquiring it.
- **Compensating rollbacks and webhooks:** Guard compensating restores with a version check so they don't clobber concurrent writes. Mark a webhook `completed` only *after* its side effects finish (using a leased `processing` state rather than an irrevocable `ON CONFLICT DO NOTHING` insert before external calls).
- **Find:** `fetch(`, `stripe.`, `resend.`, `openai.`, `sendEmail`, or webhooks inside `transaction(` or before the state write; `after(` or queue enqueues inside transactions; and unbacked permission/index rebuilds after visibility changes.
- **Clear:** Locks held across one bounded non-overlapping external call (token refresh, serialized external state sync).

## Chunked bulk writes

Covers `#chunked-bulk-writes`. Unbounded retention deletes, full-table updates, large-parent cascade purges, and huge bulk inserts hold row locks for minutes, flood WAL and InnoDB undo logs, block SQLite writers, and crash at bind-parameter limits (65,535 on Postgres; 999 or 32,766 on SQLite):

```sql
-- Good: delete in committed bounded chunks (or drop old time partitions)
delete from events
where id in (
  select id from events
  where created_at < now() - interval '90 days'
  order by id
  limit 1000
);
-- Repeat in a paced loop outside one outer tx until 0 rows affected
```

Chunk bulk inserts below the engine's bind-parameter ceiling (`Math.floor(60_000 / columnCount)` on Postgres, or pass one `UNNEST`/`jsonb_to_recordset` parameter):

```ts
const chunkSize = Math.max(1, Math.floor(60_000 / columnCount));
for (let i = 0; i < rows.length; i += chunkSize) {
  await db.insert(events).values(rows.slice(i, i + chunkSize));
}
```

- **Find:** Retention `DELETE`/`UPDATE` with no `LIMIT` batch loop, `ON DELETE CASCADE` on tables with millions of child rows per tenant, and unbounded `createMany(rows)` or `IN (...ids)` calls.
- **Clear:** Partition drops (`DROP TABLE events_2025_01`), single-row or bounded small-set writes, and chunked/array-parameter bulk writes.

## Pools, errors, and timeouts

Covers `#pools-errors-and-timeouts`. Check connection lifecycle, timeouts, and TLS on every database entry point:

- **One pool per process:** Never construct `Pool`, `PrismaClient`, `DataSource`, or `Knex` per request (keep dev hot-reload singletons on `globalThis`). Cloudflare Workers are the exception: create one client per request inside `fetch` ([platform/cloudflare.md](platform/cloudflare.md)).
- **Serverless and multi-process sizing:** On single-concurrency serverless platforms like AWS Lambda, each warm instance serves one request at a time, so `Pool({ max: 20 })` across 50 instances is an upper bound of 1,000 connections. Keep module-scope pools small (`max` on `pg`, `connectionLimit` on `mysql2`, driver adapter pool options on Prisma 7, `poolOptions` on Prisma 8) and connect through a pooler ([platform/pgbouncer.md](platform/pgbouncer.md), [platform/vercel.md](platform/vercel.md)). Check the sum of web, worker, and cron pools against database limits.
- **Listeners, checkouts, and session state:** Attach `pool.on("error", ...)` on `pg` pools, release `pool.connect()` clients in `finally`, and discard (never recycle) a direct connection if session-state reset fails. Don't assume consecutive pool queries share (or differ in) backend connections, and never hold an advisory lock on one pooled connection while running locked work on a second.
- **Timeouts, MVCC, TLS, and streaming:** Set `connectionTimeoutMillis`, `statement_timeout`, `lock_timeout`, and `idle_in_transaction_session_timeout` on Postgres (via per-transaction `SET LOCAL` behind transaction poolers: [platform/pgbouncer.md](platform/pgbouncer.md)) and `max_execution_time` on MySQL. Keep long analytical reads off primary transactions so they don't pin Postgres `AUTOVACUUM` (`xmin`). Never set `ssl: { rejectUnauthorized: false }`. Stream large exports via cursors.
- **Find:** Every `Pool`, `PrismaClient`, or `postgres(` constructor, `pool.connect()` without `finally`, `rejectUnauthorized: false`, and missing timeouts or `pool.on("error")`.
- **Clear:** Per-request clients inside Cloudflare Worker `fetch`, and intentional separate pools for read replicas or distinct roles.
