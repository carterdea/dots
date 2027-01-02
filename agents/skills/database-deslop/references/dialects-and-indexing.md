# Wire-to-driver precision, SQL predicates, pagination, and indexing

Queries lose precision before or at the driver boundary (`#lossless-decoding`) or return wrong rows and miss indexes in SQL (`#null-and-range-traps` through `#index-joins-and-fks`). Load your database's dialect pack ([Postgres](dialect/postgres.md), [MySQL](dialect/mysql.md), or [SQLite](dialect/sqlite.md)) for engine-specific operators and live diagnostic queries.

## Contents

1. [Wire input and driver decoding](#wire-input-and-driver-decoding)
2. [Null and range traps](#null-and-range-traps)
3. [Index-usable predicates and `LIKE`](#index-usable-predicates-and-like)
4. [Bounded lists, deterministic sorting, and keyset pagination](#bounded-lists-deterministic-sorting-and-keyset-pagination)
5. [Indexes and foreign-key lookups](#indexes-and-foreign-key-lookups)
6. [Query plans and live diagnostics](#query-plans-and-live-diagnostics)

## Wire input and driver decoding

Covers `#lossless-decoding`. Trace precision end to end — from HTTP/JSON wire input through route validation, parameter binding, SQL casts, driver decoding, and JSON serialization. A JSON number or float parser can corrupt a 64-bit ID or decimal amount before it reaches the driver (for example, `9007199254740993` rounds to `9007199254740992` in `JSON.parse`):

```ts
// Good: require decimal strings on the wire for 64-bit IDs
const raw: unknown = body.id;
if (typeof raw !== "string" || !/^[1-9][0-9]{0,18}$/.test(raw)) {
  throw new BadRequestError("invalid id");
}
const id = BigInt(raw);
if (id > 9223372036854775807n) {
  throw new BadRequestError("id out of range");
}
```

These driver defaults also lose or misread data without raising an error:

| Trap | Where it happens | What goes wrong | Fix |
| --- | --- | --- | --- |
| 64-bit integers as `number` | `mysql2` and `better-sqlite3` by default; `pg` after `setTypeParser(20, Number)`; Drizzle `bigint({ mode: "number" })`; `node:sqlite` throws `RangeError` without `readBigInts` | Values past `2^53 - 1` round silently | Keep unbounded 64-bit values as `bigint` or strings (`id::text` in JSON); enable `supportBigNumbers`/`bigNumberStrings` on `mysql2` and `.safeIntegers(true)` on `better-sqlite3` |
| `int8`, `numeric`, `count(*)` as strings | `pg` and `postgres.js` by default | Hand-typed `number` gives `"42" + 1 === "421"` | Cast bounded counts in SQL (`count(*)::int`) or parse with an explicit range check |
| `DATE` as local midnight | `pg` default parser (OID 1082) | `'2026-03-01'` shifts to `2026-02-28` in UTC+9 | Return `'YYYY-MM-DD'` strings via `setTypeParser(1082, v => v)` or explicit ISO formatting (note `col::text` depends on `DateStyle`) |
| `NUMERIC` as float | `mysql2` `decimalNumbers: true`, `Number(row.amount)`, or SQL JSON read via `JSON.parse` | Money loses cents | Store integer minor units or exact strings; cast decimals to `::text` inside SQL-built JSON |
| Microseconds dropped by `Date` | Postgres `timestamptz` (6 digits) read into JS `Date` (3 digits) | Keyset cursors skip rows sharing a millisecond | Return timestamp cursors as strings and pass them back as strings |
| Zoneless `timestamp` read two ways | `postgres.js` parses OID 1114 in local time while Drizzle parses it as UTC | One column reads differently across clients | Use `timestamptz` for instants, or pin `TimeZone = 'UTC'` everywhere |

Always check which layer decodes the column: an ORM passing per-query parsers overrides the driver only for the types it maps.

- **Find:** `BigInt(JSON.parse(...))` on unstringified JSON numbers, `setTypeParser`, `mode: "number"` on 64-bit ids, `sql<number>` over `count(`, `Number(row.` on id or money columns, `new Date(` on cursor values, and `res.rows as {`.
- **Clear:** Integral domains proven bounded below `2^53 - 1` (row counts, byte sizes, versions), exact string-wire 64-bit IDs/decimals, and traps explicitly overridden by the decoding layer.

## Null and range traps

Covers `#null-and-range-traps`. SQL's three-valued logic and inclusive bounds break common predicates and checks:

- **`NOT IN` with `NULL`:** A single `NULL` from a subquery makes `NOT IN` return zero rows ([PostgreSQL wiki, "Don't Do This"](https://wiki.postgresql.org/wiki/Don%27t_Do_This)). Use `NOT EXISTS` and decide whether `NULL` outer values should be kept (`NOT EXISTS` keeps them; `NOT IN` drops them).
- **Nullable inequalities:** A plain `WHERE status != 'archived'` drops rows where `status IS NULL`. Use null-safe inequality (`IS DISTINCT FROM` on Postgres, `NOT (a <=> b)` on MySQL, `IS NOT` on SQLite).
- **Timestamp `BETWEEN`:** Inclusive upper bounds double-count boundary rows across consecutive ranges, while `23:59:59` drops the last second. Write half-open `ts >= $start AND ts < $end`.
- **Nullable query results and truthy arrays:** Columns from the nullable side of a `LEFT JOIN`, empty scalar subqueries, and `SUM`, `MIN`, `MAX`, and `AVG` over an empty set all yield `NULL`. In JS, an empty row array is truthy, so `if (!rows)` never triggers.
- **Find:** `not in (select`, `!=` or `<>` on nullable columns, `between` on timestamps, and `if (!rows)`.
- **Clear:** `NOT IN` over literals or `NOT NULL` columns, and `BETWEEN` on integers or whole dates.

## Index-usable predicates and `LIKE`

Covers `#index-usable-predicates`. A B-tree index only seeks when the indexed column stands bare on one side of the comparison ([Markus Winand, Use The Index, Luke](https://use-the-index-luke.com/)). Rewrite wrapped predicates as ranges, or move arithmetic onto the bound:

```sql
-- Bad: wrapping the indexed column rules out a B-tree seek
select id from orders where extract(year from created_at) = 2026;
select id from products where price_cents * 1.1 > 10000;

-- Good: half-open range and cast bound
select id from orders
where created_at >= '2026-01-01T00:00:00Z'
  and created_at <  '2027-01-01T00:00:00Z';

select id from products
where price_cents > floor(10000 / 1.1)::bigint;
```

- **Expression indexes and `AND` vs. `OR`:** Match a required column wrapper with an expression index (`lower(email)` for `WHERE lower(email) = lower($1)`). An `AND` predicate can seek when any term is indexed, whereas an `OR` needs an index for every branch; index the missing branch first, and if the plan still scans, try `UNION ALL` (deduplicating rows matching both branches).
- **Escaping `LIKE` without changing semantics:** Escape `\`, `%`, and `_` in user input passed to `LIKE` (SQLite requires an explicit `ESCAPE '\'`). Never silently rewrite a substring search (`%q%`) into a prefix search (`q%`) — keep substring semantics using `pg_trgm` on Postgres or literal `position()`/`instr()` on small tables, and use prefix searches (`LIKE escape($1) || '%'`, or `starts_with()` `[PG15+]`) only when prefix matching is the actual contract.
- **Full-text vs. substring:** Full-text search matches words and stems; use trigrams (`pg_trgm`) for arbitrary substrings.
- **Find:** Functions or arithmetic around columns in `WHERE`, concatenated user input in `like`/`ilike`, and user-fed Prisma `contains:`/`startsWith:` filters (Prisma does not auto-escape `%` or `_`).
- **Clear:** Wrapped columns backed by a matching expression index, and literal substring checks on small tables.

## Bounded lists, deterministic sorting, and keyset pagination

Covers `#bounded-keyset-pagination`. Put a validated, positive upper `LIMIT` on every list endpoint — reject unbounded caller parameters (`LIMIT NULL` on Postgres, `LIMIT -1` on SQLite), and don't mistake a tenant filter or caller date for a row bound.

Pair every bounded read with a **deterministic unique `ORDER BY`** (such as `(created_at DESC, id DESC)`), or MVCC updates and tie timestamps duplicate or drop rows. Skip running an O(N) total count beside every page on large tables — fetch `LIMIT + 1` to compute `hasMore`:

```ts
// Good: deterministic tiebreaker + LIMIT + 1 for hasMore (no O(N) count)
const rows = await prisma.post.findMany({
  where,
  orderBy: [{ createdAt: "desc" }, { id: "desc" }],
  take: pageSize + 1,
});
const hasMore = rows.length > pageSize;
const items = rows.slice(0, pageSize);
```

For deep paging, replace `OFFSET` ([Markus Winand, "No Offset"](https://use-the-index-luke.com/no-offset)) with a keyset seek matching the index (`WHERE (created_at, id) < ($1, $2)` on Postgres; expanded `OR` on MySQL: [dialect/mysql.md](dialect/mysql.md)), with full-precision timestamp strings and an explicit `NULL` policy.

Don't tail an active table with `WHERE seq > $cursor`: sequences allocate numbers before commit, so Transaction B (`seq = 42`) can commit before Transaction A (`seq = 41`), causing a consumer advancing its cursor to 42 to skip 41 permanently. Serialize stream writers or read only below the oldest in-flight writer's position.

- **Find:** `findMany`/`select` without `take`/`limit` on growing tables, unvalidated `limit` params, `LIMIT`/`findFirst` lacking a unique tiebreaker `ORDER BY`, `Promise.all([findMany, count])` on large lists, deep `OFFSET`, and `seq >`/`id >` cursors on active write tables.
- **Clear:** Lists bounded by a fixed data-model cap (state the bound), small bounded admin offsets, and intentionally streamed exports.

## Indexes and foreign-key lookups

Covers `#index-joins-and-fks`. Match index structure to the queries, joins, and parent writes the table actually serves:

- **Foreign-key indexes:** A parent `DELETE` or referenced-key `UPDATE` scans referencing tables when no usable index covers the FK columns. InnoDB auto-indexes FKs; Postgres and SQLite do not. All child FK columns must lead a valid B-tree (or single-column Hash on Postgres) index in any order (`(b, a)` covers `(a, b)`), excluding `INCLUDE` columns and arbitrary expressions. A single key-column `WHERE fk IS NOT NULL` partial index covers parent actions; narrower filters don't. Verify type/operator/collation compatibility and leaf partitions per dialect ([dialect/postgres.md](dialect/postgres.md), [dialect/sqlite.md](dialect/sqlite.md)).
- **Composite B-tree order:** Put equality columns first and range or sort columns last; a range ends the seek, leaving trailing columns to filter. Leading-key coverage is a heuristic (Postgres 18 can skip-scan low-cardinality leading columns) — verify with `EXPLAIN`.
- **Duplicate indexes:** Never drop an index from a shared prefix alone. Compare access method, full key columns and order, expressions, collations, operator classes, `INCLUDE` columns, and partial `WHERE` predicates, and never drop a unique or constraint-backing index in favor of a plain index.
- **Encrypted data vs. hashes:** Never index randomized AEAD ciphertext (no equality semantics); deterministic SHA-256 `token_hash` unique indexes are valid (`#protect-secrets-and-columns`).
- **Find:** Foreign-key columns no usable index leads with, duplicate non-unique indexes, unused new indexes (including copied library `index: true` flags), and indexes on randomized ciphertext.
- **Clear:** Foreign-key indexes in raw SQL migrations, leaf-partition indexes covering partitioned FKs, deterministic token-hash indexes, and distinct indexes differing in uniqueness, `INCLUDE` columns, collation, or predicates.

## Query plans and live diagnostics

Default to plain `EXPLAIN`, which plans without executing. Never run `EXPLAIN ANALYZE` on a write (insert, update, delete, merge, or data-modifying CTE); run live diagnostics only against an explicitly approved disposable or read-only target, and never recommend dropping an index from dev or staging stats.

Read query plans carefully before blaming a missing index:

- **Scan vs. seek:** Watch for full table scans on large tables, external disk sorts, and whole-index scans filtering rows (`Filter` with high `Rows Removed by Filter`, or MySQL `type: index`) rather than seeking via an `Index Cond` (`type: range` or `ref`). Large row-estimate gaps are a lead to inspect, not proof of stale stats.
- **Not every scan is a bug:** Don't flag deliberately unfiltered reads, `ORDER BY` sorts, the preserved side of an outer join, or tiny tables (where planners prefer a scan) as missing indexes.
- **Hidden foreign-key scans:** On Postgres, plain `EXPLAIN` on a parent write plans only the parent lookup and hides trigger reads on referencing tables (`DELETE`, `MERGE`, `INSERT ... ON CONFLICT DO UPDATE`, and key-column `UPDATE`, including partitions, rule writes, and enabled `CASCADE`/`SET NULL`/`SET DEFAULT` triggers); non-key updates (`UPDATE users SET name = $1 WHERE id = $2`) don't scan children. SQLite shows these reads when `PRAGMA foreign_keys = ON`. Mark inaccessible lookups (permissions or RLS) unchecked rather than cleared.

See [dialect/postgres.md](dialect/postgres.md), [dialect/mysql.md](dialect/mysql.md), and [dialect/sqlite.md](dialect/sqlite.md) for engine-specific read-only `EXPLAIN`, production statistics, and unindexed-FK catalog queries.
