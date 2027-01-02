# `@libsql/client` extension pack

*Verified: 2027-01-01 (`@libsql/client` 0.18, Turso and libSQL)*

Batch, transaction, local pooling, and integer precision checks for libSQL and Turso.

## 1. Guard conditional writes and pass `"write"` on batches `[audit]` `#write-batches-and-guards`

Core: `#single-transaction-handle`, `#guarded-writes`, `#safe-upserts`. A `batch()` call rolls back only on SQL errors — if a conditional write matches zero rows, later statements still run and commit. Use an interactive write transaction whenever a follow-up write depends on affected row counts:

```ts
const tx = await client.transaction("write");
try {
  const debit = await tx.execute({
    sql:
      "update accounts set balance = balance - ? " +
      "where id = ? and balance >= ?",
    args: [amt, id, amt],
  });
  if (debit.rowsAffected !== 1) throw new Error("Insufficient funds");
  await tx.execute({
    sql: "insert into ledger (account_id, delta) values (?, ?)",
    args: [id, -amt],
  });
  await tx.commit();
} catch (err) {
  await tx.rollback();
  throw err;
} finally {
  tx.close();
}
```

Choose between `batch()` and interactive transactions deliberately:

- **Zero-row batch hazard:** Calling `client.batch([conditionalDebit, postEntry], "write")` rolls back only on SQL errors, not when `conditionalDebit` matches zero rows — `postEntry` still executes and commits. Use an interactive `client.transaction("write")` checking `rowsAffected !== 1`, or enforce the dependency in SQL with a trigger or constraint that aborts the batch.
- **Unconditional write batches:** Pass `"write"` explicitly to `client.batch([...], "write")` whenever no JS decision sits between statements (or SQL constraints abort bad states), so SQLite acquires its write lock up front instead of running in `"deferred"` mode.
- **HTTP transaction lifetimes:** Interactive `client.transaction("write")` works over `libsql://` and `https://`, but holds a server stream open across round trips and can fail if idle or interrupted in serverless runtimes. Keep external HTTP calls out of transactions.
- **Conflict writes:** Avoid `INSERT OR REPLACE`, which deletes the conflicting row first, firing `ON DELETE CASCADE` and suppressing unique violations ([dialect/sqlite.md](../dialect/sqlite.md)).
- **Find:** Conditional `UPDATE` statements followed by dependent `INSERT`s inside `client.batch(`, write `client.batch(` calls omitting `"write"`, and `INSERT OR REPLACE`.
- **Clear:** Unconditional multi-statement `client.batch([...], "write")` calls, batches guarded by SQL constraints or aborting triggers, and interactive `client.transaction("write")` blocks checking `rowsAffected`.

## 2. Configure local pools and connection pragmas in client options `[audit]` `#local-connection-pooling`

Core: `#pools-errors-and-timeouts`, `#sql-invariants`. Local file URLs and in-memory or replica URLs manage connections differently in `@libsql/client` 0.18:

- **Pool vs. single connection:** Local `file:` URLs open a pool of up to `concurrency` connections (20 by default), whereas `:memory:` databases and embedded replicas use one connection and fail with `TRANSACTION_ACTIVE` on concurrent calls during an open transaction.
- **Per-connection pragmas:** Calling `execute("PRAGMA ...")` applies to only one pooled connection. Pass `timeout` and connection options in `createClient(...)` instead, and verify `PRAGMA foreign_keys` against the actual target (local file and remote server defaults differ).
- **Find:** Startup scripts running `client.execute("PRAGMA ...")` against pooled `file:` URLs, and concurrent transactions targeting `:memory:` or embedded replicas without serialization.
- **Clear:** Connection options configured in `createClient(...)`, and serialized access on single-connection targets.

## 3. Set `intMode` for 64-bit integers `[audit]` `#libsql-int-mode`

Core: `#lossless-decoding`. Under the default `intMode: "number"`, reading an integer outside ±(2^53 - 1) throws `RangeError` on both local and remote databases. Configure bigint or string integer mode wherever 64-bit integers are stored:

```ts
import { createClient } from "@libsql/client";

const client = createClient({
  url: process.env.TURSO_DATABASE_URL!,
  authToken: process.env.TURSO_AUTH_TOKEN,
  intMode: "bigint",
});
```

- **Find:** Calls to `createClient(` omitting `intMode` on schemas storing 64-bit ids, snowflakes, or large counters.
- **Clear:** Clients configured with `intMode: "bigint"` or `intMode: "string"`, or schemas storing only bounded integers.
