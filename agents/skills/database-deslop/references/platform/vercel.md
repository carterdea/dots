# Vercel extension pack

*Verified: 2027-01-01 (Fluid compute, `@vercel/functions`, and Cron Jobs)*

Connection pooling under Fluid compute, `waitUntil` durability, and cron checks for Vercel deployments.

## 1. Attach Fluid compute pools and bound classic concurrency `[audit]` `#fluid-compute-pools`

Core: `#pools-errors-and-timeouts`. Fluid compute is the default for new Vercel projects: one function instance serves concurrent requests on a shared module-scope pool and pauses when idle. Attach the pool to the instance lifecycle with `attachDatabasePool`:

```ts
import { Pool } from "pg";
import { attachDatabasePool } from "@vercel/functions";

const pool = new Pool({
  connectionString: process.env.DATABASE_URL,
  idleTimeoutMillis: 5_000,
  connectionTimeoutMillis: 5_000,
});

attachDatabasePool(pool);
```

Check pool lifecycle hooks, concurrency bounds, and per-client sizing options:

- **Supported pools:** Calling `attachDatabasePool(pool)` closes idle connections before suspension for `pg`, `mysql2`, `mariadb`, `mongodb`, `ioredis`, and `cassandra-driver`.
- **Classic single-concurrency functions:** With Fluid compute off, each warm instance serves one request at a time, so `Pool({ max: 20 })` across 50 instances sets an upper bound of `max × instances` (1,000 connections) rather than observed concurrency. Keep the module-scope pool small, or connect through a pooler ([platform/pgbouncer.md](../platform/pgbouncer.md)).
- **Pool settings by client:** Keep each request to one checkout, and set `idleTimeoutMillis` and `connectionTimeoutMillis` on `pg`. Size limits live in `max` on `pg`, `connectionLimit` on `mysql2`, `connection_limit` in the URL on Prisma 6, driver adapter pool options on Prisma 7, and `poolOptions` on Prisma 8.
- **Find:** Module-scope `pg` or `mysql2` pools on Fluid compute missing `attachDatabasePool`, large pools on classic functions without a pooler, and per-request `new Pool()` calls.
- **Clear:** Module-scope pools attached with `attachDatabasePool`, small pools behind a transaction pooler, and HTTP serverless drivers that do not hold persistent sockets.

## 2. Keep required writes out of `waitUntil` and schedule after commit `[audit]` `#waituntil-durability`

Core: `#guarded-writes`, `#post-commit-side-effects`. Calling `waitUntil()` from `@vercel/functions` keeps a function alive after sending the response up to its max duration; Next.js `after()` shares the same lifecycle:

- **Best-effort execution:** Never put required state writes or one-time token consumption inside `waitUntil`; commit spent OAuth codes and reset tokens before returning the response.
- **After-commit side effects:** Schedule webhooks, emails, and analytics in `waitUntil` only after the database transaction commits.
- **Find:** Calls to `waitUntil(` deleting tokens, updating balances, or invoked inside an uncommitted transaction callback.
- **Clear:** Non-critical logging, analytics, or cache revalidation scheduled in `waitUntil` after the transaction commits.

## 3. Guard Vercel Cron overlaps and deduplicate hosted queues `[audit]` `#cron-overlaps-and-queues`

Core: `#fenced-queue-leases`, `#safe-retries-and-idempotency`. Vercel Cron Jobs invoke standard Vercel Functions in UTC on production deployments only, with no automatic retry on timeout or unhandled error:

- **Cron overlaps:** Any cron whose `maxDuration` exceeds its schedule interval can overlap itself. Guard it with a leased lock released in `finally`, or make every item idempotent.
- **Durable retries:** Treat Vercel Cron Jobs as schedules, not at-least-once queues. For durable retries or fan-out, use Vercel Queues, QStash, or another queue with explicit deduplication ids and concurrency limits.
- **Find:** Entries in `vercel.json` `crons` running non-idempotent work without an overlap lock, and QStash or queue handlers lacking deduplication ids.
- **Clear:** Idempotent or lease-locked cron handlers, and queue consumers enforcing unique deduplication keys in SQL.
