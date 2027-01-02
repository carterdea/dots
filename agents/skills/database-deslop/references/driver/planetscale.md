# PlanetScale extension pack

*Verified: 2027-01-01 (`@planetscale/database` 1.19 / 2.0; PlanetScale MySQL on Vitess)*

Deploy-request, foreign-key, and HTTP driver checks for PlanetScale MySQL on Vitess.

## 1. Review deploy-request DDL and assert SQL-only objects `[audit]` `#deploy-request-migrations`

Core: `#review-pending-ddl`, `#versioned-migrations`, `#custom-sql-migrations`. Load [dialect/mysql.md](../dialect/mysql.md) alongside this pack. On PlanetScale's branch workflow, schema edits go to a development branch (often via `prisma db push`) and reach production through online deploy requests:

- **Versioned deploys:** Applying `db push` to a development branch and merging through a deploy request is versioned and does not violate `#versioned-migrations`.
- **Reviewing DDL:** Repositories on this flow may have no migration files; review the deploy request's DDL and record its id, or note in the audit that the repo does not expose it.
- **SQL-only objects:** Custom `CHECK` constraints and generated columns added in deploy requests are not recreated by `db push` on dev or CI branches, so assert them in CI.
- **Find:** Deploy scripts pushing directly to the production branch, unreviewed deploy-request DDL, and SQL-only `CHECK` or generated columns omitted from CI checks.
- **Clear:** Dev-branch `db push` workflows promoted via reviewed deploy requests with CI assertions for SQL-only constraints.

## 2. Audit `relationMode = "prisma"` and index every relation scalar `[audit]` `#planetscale-foreign-keys`

Core: `#sql-invariants`, `#on-delete-actions`, `#index-joins-and-fks`. Prisma setups on PlanetScale often set `relationMode = "prisma"`, which emits no database foreign keys — referential actions run only through Prisma Client deletes, so raw SQL and other clients can orphan rows:

- **Single datasource report:** Report `relationMode = "prisma"` once at the datasource rather than on every relation.
- **Relation indexes:** Require an index on every relation scalar column so joins and emulated deletes do not scan tables.
- **Foreign-key support:** Check whether PlanetScale's native foreign-key constraint support is enabled on the database before recommending SQL foreign keys.
- **Find:** Schemas with `relationMode = "prisma"` missing `@@index` on relation scalar fields, or raw SQL deletes bypassing Prisma's emulated cascades.
- **Clear:** Datasources using native PlanetScale foreign keys, or `relationMode = "prisma"` schemas with every relation scalar indexed and all writes routed through Prisma Client.

## 3. Bind parameters by version, guard `rowsAffected`, and parse UTC `[audit]` `#http-driver-transactions`

Core: `#lossless-decoding`, `#parameterize-raw-sql`, `#single-transaction-handle`, `#guarded-writes`. Distinguish HTTP request count from transaction boundaries, match parameter formatting to the installed driver major version, and abort dependent writes when a guarded update matches zero rows:

```ts
import { format } from "sql-escaper";

// Each standalone execute() is one HTTP request and autocommit tx.
// conn.transaction() still sends HTTP per query within one DB tx.
await conn.transaction(async (tx) => {
  // @planetscale/database 1.19 accepts parameter arrays:
  // const debit = await tx.execute(debitSql, [amt, id, amt]);

  // @planetscale/database 2.0 rejects array/object params;
  // format queries beforehand with sql-escaper (or an ORM adapter):
  const debit = await tx.execute(
    format(
      "update accounts set balance = balance - ? " +
        "where id = ? and balance >= ?",
      [amt, id, amt],
    ),
  );
  if (debit.rowsAffected !== 1) throw new Error("Insufficient funds");

  await tx.execute(
    format(
      "insert into ledger (account_id, delta) values (?, ?)",
      [id, -amt],
    ),
  );
});

// DATETIME strings carry no zone; parse as UTC explicitly
const createdAt = new Date(row.created_at.replace(" ", "T") + "Z");
```

Verify driver version compatibility, default casts, and session limits:

- **Driver 1.19 vs. 2.0 binding:** Version 1.19 interpolates array (`execute(sql, [args])`) and named parameter arguments internally, whereas version 2.0 removed built-in parameter interpolation and throws on parameter arrays or objects — format queries with `sql-escaper` or an ORM adapter instead, never raw string interpolation.
- **Default string casts:** By default, `@planetscale/database` returns strings for `INT64`, `UINT64`, `DECIMAL`, `DATETIME`, `DATE`, `TIMESTAMP`, and `TIME`, keeping money and 64-bit ids exact until code coerces them with `Number()`.
- **No cross-request session state:** Temporary tables and `GET_LOCK()` do not persist across standalone HTTP requests or Vitess tablets; use row locks inside `conn.transaction()` or unique idempotency keys instead.
- **Find:** Sequential standalone `execute()` calls assuming atomicity, `conn.transaction()` blocks that ignore `rowsAffected` after conditional writes, parameter arrays passed on `@planetscale/database` 2.0, custom `cast` overrides coercing 64-bit or decimal values to `Number()`, and `new Date(row.` on `DATETIME` strings without `"Z"`.
- **Clear:** Guarded writes checking `rowsAffected` inside `conn.transaction()`, version-matched parameter binding (`format()` on 2.0 or array args on 1.19), and explicit UTC `DATETIME` parsing.
