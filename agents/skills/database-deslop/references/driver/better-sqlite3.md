# `better-sqlite3` extension pack

*Verified: 2027-01-01 (`better-sqlite3` 13)*

Synchronous transaction, integer precision, and pragma checks for better-sqlite3.

## 1. Keep transaction callbacks synchronous and use `.immediate()` `[audit]` `#sync-immediate-transactions`

Core: `#single-transaction-handle`, `#guarded-writes`. Because better-sqlite3 is synchronous, `db.transaction(fn)` requires a synchronous callback. Passing an async callback throws, rolls back writes before the first `await`, and leaves later writes committing outside any transaction:

```ts
// Bad: throws on returned promise, rolls back row 1,
// then commits row 2 after the await outside any transaction
const badWrite = db.transaction(async () => {
  insertOne.run(1);
  await Promise.resolve();
  insertTwo.run(2);
});

// Good: synchronous callback taking the write lock up front
const writeBoth = db.transaction((a: number, b: number) => {
  insertOne.run(a);
  insertTwo.run(b);
});
writeBoth.immediate(1, 2);
```

Run async work before or after the transaction. Under `WAL`, call `.immediate(...)` on transactions that read before writing so SQLite acquires the write lock up front instead of failing with `SQLITE_BUSY` mid-transaction ([dialect/sqlite.md](../dialect/sqlite.md)).

- **Find:** Any `async` callback passed to `db.transaction(` directly or through Drizzle's `better-sqlite3` adapter, and read-then-write transactions omitting `.immediate(`.
- **Clear:** Synchronous `db.transaction(` callbacks called with `.immediate(...)` for read-then-write flows, and plain transactions for read-only snapshots.

## 2. Enable safe integers for 64-bit values `[audit]` `#safe-integers`

Core: `#lossless-decoding`. By default, better-sqlite3 returns integers as JS numbers, silently rounding past 2^53 - 1 (9007199254740993 becomes 9007199254740992). Enable `bigint` reads globally or per statement for 64-bit ids and large counters:

```ts
db.defaultSafeIntegers(true);

// Or enable per statement:
const stmt = db
  .prepare("select id from events where id = ?")
  .safeIntegers(true);
```

- **Find:** Queries reading 64-bit snowflake ids, external ids, or large counters without `defaultSafeIntegers(true)` or `.safeIntegers(true)`.
- **Clear:** Databases enabling `defaultSafeIntegers(true)`, statements calling `.safeIntegers(true)`, or schemas whose integer columns stay within safe JS bounds.

## 3. Configure `WAL`, busy timeouts, and foreign-key pragmas accurately `[audit]` `#sqlite-connection-defaults`

Core: `#pools-errors-and-timeouts`, `#sql-invariants`. Check which SQLite settings standard `better-sqlite3` builds already configure and which still require explicit setup:

- **Foreign keys and busy timeout:** Standard `better-sqlite3` builds compile with `SQLITE_DEFAULT_FOREIGN_KEYS=1` (well before v13, unless built with a custom SQLite amalgamation) and default to `timeout: 5000`. Verify code neither disables `foreign_keys` nor overrides `timeout` to `0`.
- **Journal mode:** Multi-reader web apps still need `PRAGMA journal_mode = WAL`, which persists in the database file.
- **Write locking:** Setting `busy_timeout` does not retry a deferred transaction that upgrades from a read to a write after another writer commits; use `.immediate(...)` ([dialect/sqlite.md](../dialect/sqlite.md)).
- **Find:** Code running `PRAGMA foreign_keys = OFF` outside controlled table rebuilds, `timeout: 0` in constructor options, and multi-reader apps leaving the database in rollback journal mode.
- **Clear:** Standard builds relying on default `foreign_keys = 1` and `timeout: 5000` alongside `PRAGMA journal_mode = WAL` and `.immediate(...)` writes.
