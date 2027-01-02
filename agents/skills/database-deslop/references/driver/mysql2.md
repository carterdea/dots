# `mysql2` extension pack

*Verified: 2027-01-01 (`mysql2` 3.26 and `mysql2/promise`)*

Decoding, transaction, and prepared-statement checks for mysql2.

## 1. Preserve 64-bit numbers, decimals, and UTC datetimes `[audit]` `#lossless-mysql2-decoding`

Core: `#lossless-decoding`, `#temporal-types`, `#exact-money-types`. Configure 64-bit integer strings, exact decimals, pool sizing, and UTC parsing when creating a pool:

```ts
const pool = mysql.createPool({
  uri: process.env.DATABASE_URL,
  connectionLimit: 10,
  supportBigNumbers: true,
  bigNumberStrings: true,
  decimalNumbers: false,
  timezone: "Z",
});
```

Default `mysql2` options silently round large integers, convert decimals to floats when misconfigured, or shift `DATETIME` values across host time zones because the client `timezone` option governs conversion rather than server defaults:

| MySQL type | Default behavior | Safe fix |
| --- | --- | --- |
| `BIGINT` | Returned as JS `number`, rounding past `2^53 - 1` (`9007199254740993` becomes `9007199254740992`) | Enable `supportBigNumbers: true` and `bigNumberStrings: true` for 64-bit ids, snowflakes, or large counters |
| `DECIMAL`, `SUM()`, `AVG()` | Returned as strings (concatenating on `+ 1`); setting `decimalNumbers: true` turns them into lossy floats | Keep `decimalNumbers: false` for money, and cast bounded integer aggregates in SQL (`CAST(SUM(x) AS SIGNED)`) |
| `DATETIME` | Converted using the client's `timezone` option (defaulting to local time), regardless of MySQL server defaults | Set `timezone: "Z"` on the client and store UTC |

- **Find:** Calls to `createPool(` or `createConnection(` missing `supportBigNumbers` and `bigNumberStrings` on schemas with `BIGINT` columns, `decimalNumbers: true` on money schemas, and missing `timezone: "Z"`.
- **Clear:** Pools configured with `supportBigNumbers: true`, `bigNumberStrings: true`, `decimalNumbers: false`, and `timezone: "Z"`, or schemas using only bounded integers and UTC epoch integers.

## 2. Run multi-statement transactions on one pooled connection `[audit]` `#single-connection-transactions`

Core: `#single-transaction-handle`. Calling `pool.query("START TRANSACTION")` followed by `pool.query("INSERT ...")` does not bind statements to one connection, breaking atomicity and leaking an open transaction. Check out one connection and release it in `finally`:

```ts
const conn = await pool.getConnection();
try {
  await conn.beginTransaction();
  await conn.execute(
    "update accounts set balance = balance - ? where id = ?",
    [amount, accountId],
  );
  await conn.execute(
    "insert into ledger (account_id, delta) values (?, ?)",
    [accountId, -amount],
  );
  await conn.commit();
} catch (err) {
  await conn.rollback();
  throw err;
} finally {
  conn.release();
}
```

- **Find:** Direct `pool.query("START TRANSACTION")` or `pool.execute("BEGIN")` calls, and `pool.getConnection()` checkouts missing `conn.release()` in `finally`.
- **Clear:** Single-connection transactions using `pool.getConnection()`, `beginTransaction()`, `commit()`, `rollback()`, and `conn.release()` inside `finally`.

## 3. Bind parameters safely, bound prepared statements, and verify TLS `[audit]` `#prepared-statements-and-tls`

Core: `#parameterize-raw-sql`, `#pools-errors-and-timeouts`, `#chunked-bulk-writes`. Check how queries bind parameters, how `execute()` caches prepared statements, and how pools configure limits and TLS:

- **Client formatting vs. prepared statements:** Calling `query(sql, params)` formats `?` parameters as text on the client, whereas `execute(sql, params)` prepares binary-protocol statements on MySQL. Both bind values safely; string concatenation and unvalidated `??` identifier placeholders open SQL injection.
- **Multi-statements:** Never enable `multipleStatements: true` on an application pool, or one injection can run `; DROP TABLE ...`.
- **Prepared-statement cache:** Every distinct SQL string passed to `execute()` caches a prepared statement per connection, so variable-length `IN (?, ?, ...)` lists exhaust the cache. Bound list lengths, set `maxPreparedStatements`, or pass one JSON parameter to `JSON_TABLE` ([orm-and-round-trips.md](../orm-and-round-trips.md#validated-list-membership-without-cache-churn)); Knex and most ORMs call `query()` instead.
- **Pool limits and TLS:** Set `connectionLimit` explicitly for the runtime, and never ship `ssl: { rejectUnauthorized: false }` for a remote server.
- **Find:** Config with `multipleStatements: true`, `execute(` with dynamically built `IN` lists, interpolated SQL strings, unvalidated `??` identifiers, and `rejectUnauthorized: false` outside local development.
- **Clear:** Parameterized `query()` or fixed-shape `execute()` calls, `JSON_TABLE` for variable-length lists, and verified TLS certificates.
