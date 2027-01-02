# SQLite extension pack

*Verified: 2027-01-01 (SQLite 3.37 and later; `better-sqlite3`, `node:sqlite`, D1, and libSQL)*

SQLite, D1, and libSQL equivalents, safe table-rebuild procedures, single-writer concurrency, and pragma diagnostics for the core SQL rules.

## 1. Use `STRICT` tables, non-null keys, and whitespace checks `[design]` `#sqlite-types-and-whitespace`

Core: `#nulls-and-collation`, `#normalize-and-key-tables`, `#temporal-types`, `#dialect-types-and-names`. Declare strict tables, explicit non-blank checks, unambiguous timestamps, and partial unique indexes:

```sql
create table users (
  id integer primary key,
  email text not null,
  name text not null
    check (trim(name, ' ' || char(9) || char(10) || char(13)) <> ''),
  active integer not null default 1 check (active in (0, 1)),
  archived_at text,
  created_at text not null default (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
) strict;

create unique index users_active_email_uidx
  on users (email) where archived_at is null;
```

Account for SQLite's type affinity, rowid aliases, and ASCII-only case folding on every schema:

- **Strict tables and booleans:** Type affinity lets `'abc'` into an `INTEGER` column. Declare hand-written tables `STRICT` (`INT`, `INTEGER`, `REAL`, `TEXT`, `BLOB`, and `ANY` only — incompatible with Prisma's `BOOLEAN`, `DATETIME`, `VARCHAR`, and `NUMERIC`), and model booleans as `INTEGER NOT NULL CHECK (active IN (0, 1))`.
- **Primary keys and nullability:** Keep `INTEGER PRIMARY KEY` for auto-numbered tables — it is already a 64-bit signed `rowid` alias, and replacing it with `BIGINT` breaks the alias and fails in `STRICT` tables. Ordinary non-strict rowid tables accept multiple `NULL`s in `TEXT PRIMARY KEY`, so always declare `TEXT PRIMARY KEY NOT NULL`.
- **Non-blank string checks:** Plain `trim(col) <> ''` strips only ASCII spaces (`0x20`); use `CHECK (trim(col, ' ' || char(9) || char(10) || char(13)) <> '')` to reject tabs and newlines.
- **Instants and partial indexes:** Store instants as ISO-8601 UTC `TEXT`, or integer epochs with the unit in the column name (`*_s`, `*_ms`) so seconds aren't passed to `new Date()` and shifted to 1970. Partial indexes (`WHERE archived_at IS NULL`) work as on Postgres.
- **ASCII-only case folding:** Without ICU (absent in `better-sqlite3`, `node:sqlite`, and D1), `lower()`, `upper()`, `LIKE`, and `COLLATE NOCASE` fold only A–Z and disagree with JavaScript `toLowerCase()` on accented or Cyrillic text. Normalize case in one place only.
- **Find:** Hand-written non-`STRICT` tables, `BIGINT PRIMARY KEY`, `TEXT PRIMARY KEY` without `NOT NULL`, `trim(col) <> ''` without tabs/newlines, unitless epoch columns, and `lower()` assumed to fold Unicode.
- **Clear:** Prisma-managed schemas where `STRICT` is incompatible, `INTEGER PRIMARY KEY` rowid aliases, and `TEXT PRIMARY KEY NOT NULL` or `STRICT` tables.

## 2. Enforce null-safe JSON checks and column-scoped triggers `[audit]` `#sqlite-json-and-triggers`

Core: `#polymorphic-rows`, `#database-primitives`. Probe JSON support on SQLite 3.37 (built-in by default from 3.38). Missing JSON keys evaluate to `NULL` and pass a check constraint, so wrap variant predicates in a null-safe `CASE` that also rejects blank strings (forbidding arbitrary extra keys needs a trigger or app-layer validation):

```sql
-- Null-safe required fields, non-blank address, cross-variant exclusion
create table notifications (
  id integer primary key,
  user_id integer not null references users (id),
  config text not null check (
    case
      when json_valid(config) and json_type(config) is 'object' then
        (
          json_extract(config, '$.channel') is 'email'
          and json_type(config, '$.address') is 'text'
          and length(trim(
            json_extract(config, '$.address'),
            ' ' || char(9) || char(10) || char(13)
          )) > 0
          and json_type(config, '$.url') is null
          and json_type(config, '$.secret_id') is null
        )
        or (
          json_extract(config, '$.channel') is 'webhook'
          and json_type(config, '$.url') is 'text'
          and json_type(config, '$.secret_id') is 'text'
          and json_type(config, '$.address') is null
        )
      else 0
    end
  )
) strict;
```

For `updated_at`, avoid guarding an `AFTER UPDATE` trigger with `WHEN new.updated_at = old.updated_at`: stale full-row saves move the timestamp backwards, and same-millisecond writes under recursive triggers fail with a nesting error. List the domain columns in `AFTER UPDATE OF ...` so the trigger can't refire itself:

```sql
-- Fires only for listed columns, never on its own UPDATE
create trigger users_set_updated_at
  after update of email, name on users
  for each row
begin
  update users
  set updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
  where id = old.id;
end;
```

Watch two SQLite trigger subtleties whenever columns or queries change:

- **Invisible in `RETURNING`:** Writes made by an `AFTER UPDATE` trigger are **not** reflected in `UPDATE ... RETURNING`; re-read or compute `updated_at` in the `UPDATE` itself when the caller needs the new value immediately.
- **Silent unknown columns:** An `AFTER UPDATE OF col` clause silently ignores column names that don't exist on the table, so re-check every trigger's column list after any column rename.
- **Find:** Bare `json_extract(...)` inside `CHECK` without `CASE`, email checks accepting empty or whitespace-only addresses, `WHEN new.updated_at = old.updated_at` triggers, callers reading trigger-set `updated_at` from `RETURNING`, and renamed columns left stale in `AFTER UPDATE OF`.
- **Clear:** Null-safe `CASE` JSON checks tested against `{}` and blank values, and verified `AFTER UPDATE OF` column lists.

## 3. Rebuild parent tables safely and restore `foreign_keys` `[audit]` `#sqlite-table-rebuilds`

Core: `#review-pending-ddl`, `#non-blocking-ddl`, `#expand-and-contract`. Altering column types, adding `STRICT`, or modifying constraints usually requires rebuilding the table on a dedicated connection.

Never substitute `PRAGMA defer_foreign_keys = ON`: it does **not** suspend `ON DELETE CASCADE`, so dropping a parent still deletes cascading children while `PRAGMA foreign_key_check` returns zero rows. Run every parent-table rebuild in five steps:

1. **Save and disable before `BEGIN`:** Read and save the connection's prior `PRAGMA foreign_keys` value, run `PRAGMA foreign_keys = OFF` **before** `BEGIN` (it is a no-op inside an open transaction; if a runner like Drizzle opens the transaction, disable it on the runner connection beforehand), and verify it reads back `0`.
2. **Swap inside one transaction:** Inside `BEGIN IMMEDIATE ... COMMIT`, create the new table, copy the rows, save the SQL of every dependent from `sqlite_schema`, drop the views and other tables' triggers that reference the table, drop the old table, and rename the new table into place. If one of those views or triggers is still there, the rename fails with `error in view ...: no such table` (unless `legacy_alter_table` is on, as it is in Apple's build).
3. **Recreate dependents:** In the same transaction, recreate every index, trigger, and view from the saved SQL.
4. **Verify counts and keys:** Verify expected parent and child row counts and identities, consume every row returned by `PRAGMA foreign_key_check`, and roll back if any row is returned.
5. **Restore and verify afterward:** After `COMMIT` or `ROLLBACK`, restore `PRAGMA foreign_keys` to its saved setting and verify the readback before reusing the connection — discard the connection if restoration fails.

Here is the full dedicated-connection sequence:

```sql
-- Dedicated connection: save prior value, disable before BEGIN
pragma foreign_keys;       -- save prior setting (0 or 1)
pragma foreign_keys = off;
pragma foreign_keys;       -- must return 0

begin immediate;
create table users_new (/* new definition */) strict;
insert into users_new select * from users;
-- Save dependents' SQL from sqlite_schema, then drop each view and each
-- trigger on another table that references users
drop view active_users;
drop table users;
alter table users_new rename to users;
-- Recreate indexes, triggers, views; check parent & child row counts
pragma foreign_key_check;  -- consume all rows; rollback if any returned
commit;

-- Always run in finally (commit or rollback), verify, or close connection
pragma foreign_keys = on;  -- restore saved setting
pragma foreign_keys;       -- must match saved setting
```

- **Find:** Table rebuilds calling `PRAGMA foreign_keys = OFF` inside `BEGIN`, relying on `PRAGMA defer_foreign_keys = ON` over cascading FKs, skipping `PRAGMA foreign_key_check`, renaming the new table into place while a view or another table's trigger still references it, or returning a connection to a pool without restoring and verifying `foreign_keys`.
- **Clear:** Dedicated-connection rebuilds that disable before `BEGIN`, check row counts and every `foreign_key_check` row, and restore and verify `foreign_keys` in `finally` (or close the connection on error).

## 4. Zero deleted PII with `secure_delete` or `VACUUM` `[audit]` `#sqlite-secure-delete`

Core: `#soft-deletes`, `#protect-secrets-and-columns`. By default, SQLite marks deleted pages free without zeroing their bytes, so deleted PII, tokens, and secrets remain readable in the `.db` and WAL files until overwritten.

Enable `PRAGMA secure_delete = ON` per connection (or run `VACUUM` on a schedule or after bulk PII deletion) whenever local or replicated SQLite files store sensitive data:

```sql
-- Zero freed content on DELETE/UPDATE; reclaim and checkpoint after bulk
pragma secure_delete = on;
vacuum;
pragma wal_checkpoint(truncate);
```

- **WAL retention:** Prior page images stay in the WAL file until checkpointed and truncated, so pair bulk PII purges with `VACUUM` and `PRAGMA wal_checkpoint(TRUNCATE)` when immediate erasure on disk is required.
- **Find:** Local or replicated SQLite databases storing PII, tokens, or secrets that delete records without `PRAGMA secure_delete = ON` or scheduled `VACUUM`.
- **Clear:** Non-sensitive cache databases, or connections configuring `PRAGMA secure_delete = ON` (plus `VACUUM` after bulk deletions).

## 5. Prevent `SQLITE_BUSY_SNAPSHOT`, async leaks, and `INSERT OR REPLACE` `[audit]` `#sqlite-transactions-and-upserts`

Core: `#single-transaction-handle`, `#guarded-writes`, `#atomic-json-updates`, `#safe-upserts`, `#safe-retries-and-idempotency`. Account for single-writer locking, synchronous callbacks, safe upserts, and SQL JSON updates:

- **Snapshot lock upgrades (`517`):** Under `WAL`, a deferred `BEGIN` that reads and later upgrades to a write after another writer commits raises `SQLITE_BUSY_SNAPSHOT` (extended error `517`), which `busy_timeout` never resolves. Prevent it with `BEGIN IMMEDIATE` (`.immediate()` in `better-sqlite3`), or roll back and retry the whole transaction.
- **Synchronous callbacks:** Transactions in `better-sqlite3` and `node:sqlite` are synchronous; an `async` callback leaves writes after the first `await` running outside the transaction.
- **Avoid `INSERT OR REPLACE`:** Replacing deletes the conflicting row first, firing `ON DELETE CASCADE`, resetting omitted columns, and hiding unique violations from retry loops. Use plain `INSERT` or `INSERT ... ON CONFLICT DO UPDATE`.

For JSON columns, update targeted paths in SQL with `json_set` instead of reading and overwriting the entire document in JavaScript. `json_set` takes several paths at once and matches a JS spread; wrap object, array, boolean, and null values in `json(?)`. Use `json_patch` only when the API promises RFC 7396 merging: it merges nested objects and deletes keys whose patch value is `null`.

```sql
-- Atomic update of one or more keys
update users
set preferences = json_set(coalesce(preferences, '{}'), '$.theme', ?, '$.digest', json(?))
where id = ?;

-- RFC 7396 merge: nested objects merge, null deletes the key
update users
set preferences = json_patch(coalesce(preferences, '{}'), ?)
where id = ?;
```

- **Find:** Deferred `BEGIN` transactions that read then write, `async` callbacks inside `better-sqlite3` or `node:sqlite` transactions, `INSERT OR REPLACE`, and JS read-modify-write loops on JSON columns.
- **Clear:** Write transactions starting with `BEGIN IMMEDIATE` (or whole-transaction retries on `517`), synchronous callbacks, `ON CONFLICT DO UPDATE`, and `json_set`, or `json_patch` where merge semantics are intended.

## 6. Configure connection pragmas, hosted batches, and fenced queues `[audit]` `#sqlite-pragmas-and-queues`

Core: `#fenced-queue-leases`, `#pools-errors-and-timeouts`. Match pragma placement, batching, and queue leases to the SQLite runtime in use:

- **File vs. connection pragmas:** SQLite persists `journal_mode = WAL` in the database file, while `foreign_keys` and `busy_timeout` are per connection. By default, `better-sqlite3` compiles with `SQLITE_DEFAULT_FOREIGN_KEYS=1` (unless built with a custom amalgamation), and `node:sqlite` enables foreign keys automatically — verify both pragmas on custom builds and other drivers.
- **Hosted SQLite:** Cloudflare D1 has no interactive transactions, so group dependent writes with `batch()`. On libSQL, HTTP transactions are supported, though `batch([...], "write")` is preferable whenever no JavaScript logic sits between statements.

For job queues, claim rows atomically in one statement, fence completions and stale-lease resets on `(id, status, claimed_at)`, and never key a lease on a column an `ON DELETE SET NULL` foreign key can clear:

```sql
update jobs
set status = 'processing', claimed_at = ?
where status = 'pending'
  and id in (
    select id from jobs where status = 'pending' order by id limit 10
  )
returning id, payload, claimed_at;
```

- **Find:** Missing `busy_timeout` on concurrent writers, multi-statement D1 writes outside `batch()`, libSQL `batch()` calls omitting `"write"`, and queue completions fenced only on `id`.
- **Clear:** Configured `WAL` and `busy_timeout`, `batch(..., "write")` for hosted writes, and `(id, status, claimed_at)` lease fences.

## 7. Guard null comparisons, JSON aggregates, and `CAST` coercions `[audit]` `#sqlite-queries`

Core: `#lossless-decoding`, `#null-and-range-traps`, `#accurate-joins-and-aggregates`. Watch three SQLite query traps that silently return wrong values instead of errors:

- **Null-safe inequality:** Write null-safe inequality as `status IS NOT 'archived'`.
- **Empty `LEFT JOIN` JSON arrays:** Aggregating a `LEFT JOIN` with `json_group_array(json_object(...))` returns `[{"id":null}]` when a parent has no children; add `FILTER (WHERE p.id IS NOT NULL)` or move the aggregate into a correlated subquery.
- **Permissive `CAST` on integer lists:** Validate integer arrays in JavaScript before binding them to `CAST(value AS INTEGER)` (such as over `json_each`), because SQLite silently converts `'12box'` to `12` and `'bad'` to `0`.

Combine `FILTER` and `IS NOT` when aggregating optional child rows:

```sql
select
  u.id,
  json_group_array(json_object('id', p.id, 'title', p.title))
    filter (where p.id is not null) as posts
from users u
left join posts p on p.user_id = u.id
where u.status is not 'archived'
group by u.id;
```

- **Find:** Nullable `status <> 'archived'` predicates, `json_group_array(json_object(...))` over a `LEFT JOIN` without `FILTER`, and unvalidated user strings passed into `CAST(value AS INTEGER)`.
- **Clear:** Null-safe `IS NOT` predicates, `FILTER (WHERE child.id IS NOT NULL)` or correlated subqueries, and strict integer validation in JavaScript before SQL binding.

## 8. Match foreign-key collations and compare full index definitions `[audit]` `#sqlite-indexes`

Core: `#index-joins-and-fks`. SQLite and libSQL check foreign-key lookups by effective collation and affinity, not just by column name:

- **Collation and affinity matching:** A child index with default `BINARY` collation scans against a `NOCASE` parent key, whereas a matching `NOCASE` child index seeks.
- **Partial FK indexes:** A partial index with `WHERE fk IS NOT NULL` covers parent `DELETE` and key `UPDATE` lookups; narrower filter predicates do not.
- **Duplicate expression and partial indexes:** Because `pragma_index_xinfo` omits expression and `WHERE` predicate text, compare the stored `sql` definitions in `sqlite_schema` before calling expression or partial indexes duplicates.
- **Find:** Child FK indexes whose collation or affinity differs from the parent key, narrow partial indexes assumed to cover FK lookups, and duplicate-index claims based solely on `pragma_index_xinfo`.
- **Clear:** Matching parent and child collations verified via `EXPLAIN QUERY PLAN` with `foreign_keys = ON`, and full `sqlite_schema.sql` comparisons.

## 9. Run read-only pragma, FK-plan, and index schema checks `[audit]` `#sqlite-diagnostics`

Core: `#sql-invariants`, `#index-joins-and-fks`. Run these read-only commands only against an approved target. On a fresh CLI session, foreign keys and busy timeouts often report `0` regardless of what the app sets, so verify those values in the app's connection setup too.

Read the live `PRAGMA foreign_keys` value **first** before changing any session setting, since defaults vary by build:

```sql
pragma foreign_keys;
pragma journal_mode;
pragma busy_timeout;
pragma secure_delete;
pragma foreign_key_check;
```

After recording the live value above, enable `PRAGMA foreign_keys = ON` before running `EXPLAIN` or `EXPLAIN QUERY PLAN` on a parent `DELETE` or key `UPDATE` so SQLite plans the actual referencing-table lookup:

```sql
pragma foreign_keys = on;
explain query plan delete from users where id = ?;
```

Inspect stored `CREATE INDEX` statements to compare expressions, collations, and `WHERE` predicates accurately:

```sql
select name, tbl_name, sql
from sqlite_schema
where type = 'index'
  and sql is not null
order by tbl_name, name;
```

- **Find:** Orphaned rows returned by `PRAGMA foreign_key_check`, parent write plans showing `SCAN` on referencing tables under `foreign_keys = ON`, and duplicate index claims made without reading `sqlite_schema.sql`.
- **Clear:** Clean `PRAGMA foreign_key_check`, `SEARCH` via a matching-collation index on every parent delete or key update, and verified app connection pragmas.
