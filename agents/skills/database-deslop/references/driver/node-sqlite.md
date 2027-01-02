# `node:sqlite` extension pack

*Verified: 2027-01-01 (`node:sqlite` and `DatabaseSync`, Node 24–26)*

Timeout, integer precision, and transaction checks for Node's built-in SQLite module.

## 1. Set a busy timeout when opening `DatabaseSync` `[audit]` `#busy-timeout`

Core: `#pools-errors-and-timeouts`. Built-in `DatabaseSync` enables foreign keys by default, but its busy timeout defaults to 0, so a second writer fails immediately with `SQLITE_BUSY`. Set a busy timeout in constructor options or via a pragma:

```ts
import { DatabaseSync } from "node:sqlite";

const db = new DatabaseSync("app.db", { timeout: 5000 });
```

- **Find:** Calls to `new DatabaseSync(` omitting `timeout` with no `PRAGMA busy_timeout` setup on multi-writer or concurrent web workloads.
- **Clear:** Connections passing `{ timeout: 5000 }` (or another positive wait), or single-writer CLI scripts and in-memory test databases.

## 2. Read 64-bit integers as `bigint` across Node 24+ `[audit]` `#read-bigints`

Core: `#lossless-decoding`. Unlike better-sqlite3 (which rounds silently), node:sqlite throws `RangeError` on integers outside ±(2^53 - 1), including `lastInsertRowid` after a write commits. Constructor-level `readBigInts: true` arrived in Node 24.4 (absent in Node 24.0–24.3), so older Node 24 releases need statement-level configuration:

```ts
// Node 24.4+: enable bigint reads across the database
const db = new DatabaseSync("app.db", {
  timeout: 5000,
  readBigInts: true,
});

// Node 24.0+: enable bigint reads per statement
const stmt = db.prepare("select id from events where id = ?");
stmt.setReadBigInts(true);
```

- **Find:** Queries returning 64-bit integers without `readBigInts: true` or `.setReadBigInts(true)`, and apps targeting Node 24.0–24.3 relying on constructor `readBigInts: true`.
- **Clear:** Apps on Node 24.4+ setting `{ readBigInts: true }`, statements calling `.setReadBigInts(true)`, or schemas whose integers stay within safe JS bounds.

## 3. Keep manual `BEGIN IMMEDIATE` transactions synchronous and parameterized `[audit]` `#manual-sync-transactions`

Core: `#single-transaction-handle`, `#guarded-writes`, `#parameterize-raw-sql`. Built-in `DatabaseSync` has no transaction callback, so wrap multi-statement writes manually in an immediate transaction with commit and rollback, and bind values with parameters:

```ts
db.exec("begin immediate");
try {
  const res = db
    .prepare(
      "update accounts set balance = balance - ? " +
        "where id = ? and balance >= ?",
    )
    .run(amount, id, amount);
  if (res.changes !== 1) throw new Error("Insufficient funds");
  db.exec("commit");
} catch (err) {
  db.exec("rollback");
  throw err;
}
```

Check these concurrency and SQL-binding rules:

- **Shared-connection interleaving across `await`:** A manually opened `BEGIN` transaction survives an `await` on the shared connection rather than committing automatically. The bug is concurrency: while one request suspends at `await`, unrelated concurrent requests on the same `DatabaseSync` handle execute inside that open transaction and commit or roll back with it. Keep every step between `BEGIN IMMEDIATE` and `COMMIT` synchronous.
- **Deferred ORM transactions:** Kysely on `node:sqlite` opens deferred transactions ([orm/kysely.md](../orm/kysely.md)).
- **Raw SQL:** Passing interpolated or concatenated strings to `db.prepare()` or `db.exec()` opens SQL injection.
- **Find:** Any `await` between `exec("BEGIN` and `exec("COMMIT`, interpolated template literals in `db.prepare(` or `db.exec(`, and missing `ROLLBACK` in `catch`.
- **Clear:** Synchronous `BEGIN IMMEDIATE` / `COMMIT` / `ROLLBACK` blocks using parameterized `.prepare(...).run(...)` calls.
