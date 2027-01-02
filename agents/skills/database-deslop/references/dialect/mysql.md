# MySQL extension pack

*Verified: 2027-01-01 (MySQL 8.0.16 and later, and 8.4)*

MySQL 8.0 and 8.4 equivalents, InnoDB locking semantics, DDL algorithms, and catalog diagnostics for the core SQL rules.

## 1. Declare table-level foreign keys, collations, and whitespace checks `[audit]` `#fks-collation-and-whitespace`

Core: `#sql-invariants`, `#nulls-and-collation`, `#composite-tenant-fks`. Declare foreign keys at the table level, pick case-sensitive collations for tokens, reject blank strings, and project partial uniqueness into stored generated columns:

```sql
-- MySQL 8.0.16+: table-level FK, cs collation, non-blank check
create table payment_methods (
  id bigint auto_increment primary key,
  tenant_id bigint not null,
  user_id bigint not null,
  label varchar(120) not null,
  token varchar(64) collate utf8mb4_0900_as_cs not null,
  is_default boolean not null default false,
  default_user_id bigint generated always as (
    case when is_default then user_id end
  ) stored,
  unique key payment_methods_token_uidx (token),
  unique key payment_methods_one_default_uidx (default_user_id),
  foreign key (tenant_id, user_id) references users (tenant_id, id),
  check (is_default in (0, 1)),
  check (regexp_like(label, '\\S'))
);
```

Check every table's constraints for these MySQL-specific traps:

- **Inline `REFERENCES` silently ignored:** MySQL 8.0 and 8.4 parse inline column syntax like `owner_id BIGINT REFERENCES users(id)` without creating any foreign key. Always write table-level `FOREIGN KEY (...) REFERENCES ...`, and test absent parents, cross-tenant references, and half-null composite keys (under default `MATCH SIMPLE`, a composite key with one `NULL` column skips validation).
- **Default case-insensitive collation:** The default `utf8mb4_0900_ai_ci` collation ignores case and accents, treating `'AbC123'` and `'abc123'` as duplicates. Declare `COLLATE utf8mb4_0900_as_cs` (or binary) on tokens, slugs, and case-sensitive keys.
- **Non-blank string checks:** Plain `col <> ''` and `TRIM(col) <> ''` leave tabs and newlines allowed in MySQL; use `CHECK (REGEXP_LIKE(col, '\\S'))` for non-blank strings.
- **Partial uniqueness without partial indexes:** MySQL has no filtered unique indexes, so project the active key into a `STORED` generated column that returns `NULL` for inactive rows (as `UNIQUE` allows multiple `NULL`s). Apply the same pattern to soft-deleted uniqueness, such as `active_email VARCHAR(255) GENERATED ALWAYS AS (CASE WHEN archived_at IS NULL THEN email END) STORED, UNIQUE (active_email)`.
- **Find:** Inline column `REFERENCES` clauses, composite foreign keys untested against half-null inputs, tokens or slugs relying on `utf8mb4_0900_ai_ci`, `TRIM(col) <> ''` checks, and plain `UNIQUE (email)` on soft-deleted tables.
- **Clear:** Table-level `FOREIGN KEY (...) REFERENCES ...` verified by accept and reject tests, case-insensitive emails under `utf8mb4_0900_ai_ci`, and stored generated-column unique indexes.

## 2. Constrain JSON Schema variants and exclusive-arc foreign keys `[audit]` `#json-and-exclusive-arcs`

Core: `#polymorphic-rows`, `#database-primitives`. MySQL's `JSON_SCHEMA_VALID` `[MySQL 8.0.17+]` implements JSON Schema Draft 4, so declare discriminators with enum instead of const and require an object schema with additional properties disabled:

```sql
create table notifications (
  id bigint auto_increment primary key,
  user_id bigint not null,
  config json not null,
  foreign key (user_id) references users (id),
  check (json_schema_valid('{
    "type": "object",
    "oneOf": [
      {
        "properties": {
          "channel": { "enum": ["email"] },
          "address": { "type": "string", "minLength": 3 }
        },
        "required": ["channel", "address"],
        "additionalProperties": false
      },
      {
        "properties": {
          "channel": { "enum": ["webhook"] },
          "url": { "type": "string", "minLength": 1 },
          "secret_id": { "type": "string", "minLength": 1 }
        },
        "required": ["channel", "url", "secret_id"],
        "additionalProperties": false
      }
    ]
  }', config))
);
```

For exclusive-arc foreign keys, MySQL rejects any referential action that modifies a column referenced in a `CHECK` constraint with error `3823`:

- **Rejected actions:** Foreign keys using `ON DELETE SET NULL`, `ON DELETE SET DEFAULT`, `ON UPDATE CASCADE`, `ON UPDATE SET NULL`, or `ON UPDATE SET DEFAULT`.
- **Allowed actions:** Foreign keys using `ON DELETE CASCADE`, `ON DELETE RESTRICT`, `ON UPDATE RESTRICT`, or `ON UPDATE NO ACTION`.

When `SET NULL` semantics are required, introduce a shared parent table such as `comment_threads`, or declare `ON DELETE RESTRICT` and update or delete rows inside a transaction:

```sql
-- MySQL 8.0.16+: exclusive-arc FKs without SET NULL on CHECK columns
create table comments (
  id bigint auto_increment primary key,
  post_id bigint null,
  issue_id bigint null,
  body text not null,
  foreign key (post_id) references posts (id) on delete restrict,
  foreign key (issue_id) references issues (id) on delete restrict,
  check (((post_id is not null) + (issue_id is not null)) = 1)
);
```

- **Find:** Draft 2020-12 `"const"` inside `JSON_SCHEMA_VALID`, JSON schemas missing `"type": "object"` or `"additionalProperties": false`, and `ON DELETE SET NULL` or `ON UPDATE CASCADE` paired with an exclusive-arc `CHECK`.
- **Clear:** Draft 4 `JSON_SCHEMA_VALID` constraints tested against empty and cross-variant payloads, and exclusive-arc tables using `RESTRICT` or a shared parent table.

## 3. Use strict MySQL types, `VARBINARY(16)` UUIDs, and UTC datetimes `[design]` `#mysql-types`

Core: `#normalize-and-key-tables`, `#temporal-types`, `#dialect-types-and-names`. Choose storage types that reject out-of-range inputs and avoid clustered-index bloat or blocking table copies:

| Avoid | Prefer | Why |
| --- | --- | --- |
| `TINYINT` / `SMALLINT` / `MEDIUMINT` / `INT` `AUTO_INCREMENT` | `BIGINT AUTO_INCREMENT` | Narrow keys exhaust range and need a blocking `COPY` rebuild to widen |
| Unchecked `BOOLEAN` / `TINYINT(1)` | `BOOLEAN NOT NULL CHECK (col IN (0, 1))` | `TINYINT(1)` silently accepts values like `2` through `127` without a `CHECK` |
| `CHAR(36)` `utf8mb4` or `BINARY(16)` UUID keys | `VARBINARY(16)` + `CHECK (OCTET_LENGTH(id) = 16)` | `CHAR(36)` bloats every secondary index; `BINARY(16)` right-pads short inputs with zero bytes, whereas `VARBINARY(16)` with a 16-byte check rejects short inputs under strict mode |
| `TIMESTAMP` for instants | UTC `DATETIME(6)` + `DEFAULT (UTC_TIMESTAMP(6))` | `TIMESTAMP` ends in 2038 |
| `CHAR(n)` or `utf8mb3` columns | `VARCHAR(n)` with `utf8mb4` | `CHAR(n)` space-pads; `utf8mb3` rejects 4-byte emoji |

Check legacy schemas in audit mode when `TIMESTAMP` columns store post-2038 instants (such as subscriptions or expiries) or `utf8mb3` columns accept user text.

- **Find:** New tables with narrow `AUTO_INCREMENT` keys, `BOOLEAN` or `TINYINT(1)` missing `IN (0, 1)`, `CHAR(36)` `utf8mb4` or unvalidated `BINARY(16)` UUID primary keys, and `TIMESTAMP` columns storing future instants.
- **Clear:** Existing legacy schemas where widening is deferred, and `VARBINARY(16)` UUID columns guarded by `OCTET_LENGTH(col) = 16` under strict `sql_mode`.

## 4. Guard `sql_mode`, `InnoDB`, `utf8mb4`, and trigger gaps `[audit]` `#mysql-modes-and-triggers`

Core: `#on-delete-actions`, `#database-primitives`, `#production-engine-parity`. Inspect server modes, table engines, and trigger coverage across both schema files and connection options:

- **Unsafe mode and engine overrides:** Check driver options and `information_schema` for `sql_mode=''` (turns invalid dates into `'0000-00-00'` and disables strict checks), `utf8mb3` columns (reject 4-byte emoji), and `MyISAM` tables (silently ignore foreign keys and transactions).
- **Stale `updated_at` writes:** Using `ON UPDATE CURRENT_TIMESTAMP(6)` keeps any value an ORM writes back, so stale full-row saves move the timestamp backwards ([modeling-and-primitives.md](../modeling-and-primitives.md#database-primitives)). Overwrite `updated_at` unconditionally in a `BEFORE UPDATE` trigger when stale-write protection is needed.
- **Cascade trigger gap:** MySQL triggers don't fire on rows deleted by `ON DELETE CASCADE`; archive or audit cascaded child rows explicitly inside the deleting transaction.
- **Find:** Connection options setting `sql_mode=''`, `ENGINE=MyISAM`, `CHARACTER SET utf8` or `utf8mb3`, `ON UPDATE CURRENT_TIMESTAMP` paired with stale-save risk, and triggers expected to log `ON DELETE CASCADE` removals.
- **Clear:** Strict `sql_mode` (`STRICT_TRANS_TABLES` or `STRICT_ALL_TABLES`), `InnoDB` and `utf8mb4` verified in `information_schema`, and explicit child archival inside transactions.

## 5. Pin DDL algorithms, respect row-version caps, and isolate commits `[audit]` `#mysql-ddl-algorithms`

Core: `#review-pending-ddl`, `#non-blocking-ddl`, `#production-engine-parity`. MySQL executes `ALTER TABLE` under one of three algorithms:

| Algorithm | Behavior | Examples |
| --- | --- | --- |
| `INSTANT` | Metadata-only change | Appending a column (`8.0.12+`); `ADD COLUMN` anywhere and `DROP COLUMN` (`8.0.29+`) |
| `INPLACE` | Storage-engine change; writes usually continue | Secondary indexes, many table metadata changes |
| `COPY` | Rebuilds table and blocks writes | Adding a foreign key, incompatible type or collation changes, removing an `ENUM` member |

Pin the algorithm in production DDL so MySQL fails fast instead of silently falling back to `COPY`:

```sql
alter table orders
  add index orders_customer_idx (customer_id),
  algorithm=inplace;
```

Account for MySQL's online-DDL limits, commit boundaries, and syntax differences before running migrations:

- **Algorithm `INSTANT` 64-row-version ceiling:** MySQL 8.0 and 8.4 allow at most 64 row versions per table; once reached, `ALGORITHM=INSTANT` fails with error `4092` and an unpinned `ALTER` silently falls back to `COPY` until a table rebuild resets the counter. Tables with `FULLTEXT` indexes or `ROW_FORMAT=COMPRESSED` also reject `INSTANT`.
- **Lock hints and foreign-key checks:** Omit `LOCK=NONE` on Galera-based servers such as Percona XtraDB Cluster and MariaDB Galera, which refuse it. Don't prescribe `LOCK=NONE` everywhere, and don't assume omitting it guarantees online DDL: a `text` `utf8mb4` change with `LOCK=NONE` passed on MySQL 8.4.11 and failed on 8.4.13, while the unhinted statement passed. Verify actual table-copy behavior, replicas, and server settings on the target version, and never disable `foreign_key_checks` just to obtain `INPLACE`.
- **Implicit DDL commits:** MySQL commits before and after every DDL statement except temporary-table DDL (`CREATE` or `DROP TEMPORARY TABLE`), which skips the implicit commit while still not rolling back on `ROLLBACK`. Isolate risky DDL in its own file, and combine column plus index or foreign-key additions into one `ALTER` (Knex emits separate `ALTER` statements, so a rerun guard checking only for the column skips an index after a partial failure).
- **MariaDB syntax incompatibilities:** Extensions such as `INSERT ... RETURNING`, `CREATE INDEX IF NOT EXISTS`, and `ALTER TABLE ... ADD COLUMN IF NOT EXISTS` fail with error `1064` on MySQL 8.0 and 8.4.
- **Find:** Unpinned `ALTER TABLE` on live tables, `LOCK=NONE` on Galera clusters, `SET foreign_key_checks = 0` inside online migrations, multi-statement DDL relying on transaction rollback, and MariaDB-only clauses targeting MySQL.
- **Clear:** Brand-new tables created in the same migration, pinned `ALGORITHM=INSTANT` or `ALGORITHM=INPLACE` verified on the target patch version, and single-`ALTER` column and index changes.

## 6. Set `SQL SECURITY INVOKER` on views and stored routines `[audit]` `#mysql-sql-security`

Core: `#harden-rls-views-and-roles`. MySQL views, stored procedures, and functions default to `SQL SECURITY DEFINER`, which executes with the creator's privileges rather than the caller's. Declare `SQL SECURITY INVOKER` on views and routines unless elevated privilege is intentional and audited:

```sql
create or replace
  sql security invoker
view active_orders as
  select id, tenant_id, status, created_at
  from orders
  where archived_at is null;
```

When a routine genuinely requires `SQL SECURITY DEFINER`, bind `DEFINER` to a dedicated narrow-privilege account rather than `root` or a migration admin, and validate tenant ownership inside the routine.

- **Find:** Views and stored routines omitting `SQL SECURITY INVOKER` or defined by a migration or admin user over tenant-scoped tables.
- **Clear:** Views and routines declared `SQL SECURITY INVOKER`, or audited `DEFINER` routines bound to a narrow role with explicit caller checks.

## 7. Guard InnoDB gap locks, count caps, and session locks `[audit]` `#innodb-locking`

Core: `#single-transaction-handle`, `#guarded-writes`, `#set-invariants-and-quotas`, `#safe-retries-and-idempotency`. InnoDB defaults to `REPEATABLE READ`, where gap locks and snapshot visibility differ sharply from Postgres:

- **Gap locks and deadlocks:** Unindexed `UPDATE` or `DELETE` predicates, `SELECT ... FOR UPDATE` on missing rows, and `INSERT ... ON DUPLICATE KEY UPDATE` acquire gap locks that deadlock frequently. Index write predicates and retry whole transactions on error `1213`.
- **Error rollback scope:** Deadlock (`1213`) rolls back the entire transaction, whereas lock-wait timeout (`1205`) rolls back only the failing statement unless `innodb_rollback_on_timeout` is enabled. Catching `1213` and continuing executes subsequent statements in autocommit — always rethrow inside transactions.
- **Parent locks for count caps:** Under `REPEATABLE READ`, running `SELECT COUNT(*)` after your own insert misses another transaction's uncommitted insert. Lock the parent row first (`SELECT id FROM workspaces WHERE id = ? FOR UPDATE`) before counting and inserting.
- **Session-scoped advisory locks:** MySQL's `GET_LOCK()` is bound to the session, not the transaction; always release it in `finally`, and never use it behind a transaction pooler.
- **Find:** Unindexed `UPDATE`/`DELETE` predicates, `try/catch` swallowing error `1213` inside a transaction, `COUNT(*)` quota checks without a parent `FOR UPDATE` lock, and `GET_LOCK()` used with pooled connections or without `RELEASE_LOCK()` in `finally`.
- **Clear:** Whole-transaction retry loops on `1213`, parent-row `FOR UPDATE` serialization for quotas, and dedicated non-pooled connections releasing `GET_LOCK()` in `finally`.

## 8. Avoid multi-unique upsert clashes, `VALUES()`, and JSON overwrites `[audit]` `#mysql-upserts-and-json`

Core: `#atomic-json-updates`, `#safe-upserts`. Replace deprecated `VALUES()` references with row aliases, and update JSON columns atomically in SQL instead of read-modify-write in JavaScript:

```sql
-- MySQL 8.0.19+: row alias replaces deprecated VALUES(col)
insert into api_keys (tenant_id, external_id, label)
values (?, ?, ?) as incoming
on duplicate key update
  label = incoming.label;

-- Atomic JSON updates in SQL
update users
set preferences = json_set(
  coalesce(preferences, json_object()),
  '$.theme',
  ?
)
where id = ? and tenant_id = ?;
```

Check every upsert and JSON write for these MySQL hazards:

- **Multiple `UNIQUE` indexes on upserts:** An `ON DUPLICATE KEY UPDATE` matches the first colliding unique index on the table. On a table with both `(tenant_id, slug)` and a global `UNIQUE (external_id)`, a duplicate `external_id` can silently match and overwrite another tenant's row. Scope every unique key to the tenant or split conflict checks explicitly.
- **Deprecated `VALUES(col)`:** Referencing `VALUES(col)` in `ON DUPLICATE KEY UPDATE` has been deprecated since MySQL 8.0.20 and emits warning `1287` on MySQL 8.4; use an `AS incoming` row alias instead.
- **Silent coercion with `INSERT IGNORE`:** Avoid `INSERT IGNORE`, which downgrades errors to warnings and can silently coerce invalid `ENUM` values to `''` or truncate data instead of failing.
- **Targeted JSON mutations:** Use `JSON_SET` for one or more paths, `JSON_MERGE_PATCH` only when the API promises RFC 7396 merging (nested objects merge, and `null` patch values remove keys), and `JSON_ARRAY_APPEND(COALESCE(col, JSON_ARRAY()), '$', CAST(? AS JSON))` for array appends rather than loading and rewriting the entire JSON blob in JavaScript.
- **Find:** Multi-unique tables using `ON DUPLICATE KEY UPDATE`, `VALUES(col)` inside upserts, `INSERT IGNORE`, and JS read-modify-write loops over `JSON` columns.
- **Clear:** Row-alias upserts on single-unique or tenant-prefixed-unique tables, and SQL `JSON_SET`, `JSON_MERGE_PATCH`, or `JSON_ARRAY_APPEND` updates.

## 9. Write MySQL-safe predicates, filtered aggregates, and keyset queries `[audit]` `#mysql-queries`

Core: `#pools-errors-and-timeouts`, `#null-and-range-traps`, `#bounded-keyset-pagination`, `#accurate-joins-and-aggregates`. Account for MySQL's null operators, filtered aggregates, and optimizer behavior:

- **Null-safe inequality:** Write null-safe inequality as `NOT (status <=> 'archived')`.
- **Filtered counts vs. filtered sums:** Emulate Postgres `COUNT(*) FILTER (WHERE cond)` with `CAST(COALESCE(SUM(cond), 0) AS SIGNED)` for a boolean condition. A filtered sum of amounts needs `SUM(CASE WHEN cond THEN amount END)` with explicit empty-set handling (`COALESCE(..., 0)` when zero is desired instead of `NULL`).
- **Unordered JSON arrays and timeouts:** Don't rely on `JSON_ARRAYAGG(...)` element order, which MySQL doesn't guarantee. Cap `SELECT` execution time with `max_execution_time`.

Row-value comparisons such as `(created_at, id) < (?, ?)` can scan the full ordered index (`type: index`). Expand them into an OR predicate so InnoDB can use a range scan (`type: range`), treating the rewrite as an optimizer check to verify with `EXPLAIN` rather than a universal guarantee:

```sql
-- Verify type: range with EXPLAIN over (created_at desc, id desc)
select id, title, created_at
from posts
where created_at < ?
   or (created_at = ? and id < ?)
order by created_at desc, id desc
limit 20;
```

- **Find:** Nullable `status <> 'archived'` predicates, `SUM(cond)` used where a filtered column sum was intended, code assuming `JSON_ARRAYAGG` order, and unverified tuple keyset queries.
- **Clear:** Null-safe `NOT (col <=> val)` checks, explicit `SUM(CASE WHEN ... THEN amount END)`, and keyset plans verified as `type: range` in `EXPLAIN`.

## 10. Audit duplicate `BTREE` indexes beyond InnoDB FK coverage `[audit]` `#mysql-indexes`

Core: `#index-joins-and-fks`. InnoDB manages foreign-key indexing automatically, so focus MySQL index audits on query access types and true duplicates:

- **Automatic foreign-key indexes:** InnoDB creates an index for every foreign key automatically unless a matching leading index already exists, so unindexed foreign keys aren't an InnoDB issue.
- **Exact duplicate `BTREE` comparison:** Compare visible named-column `BTREE` indexes in `information_schema.statistics` by exact column order, prefix length (`sub_part`), collation, and uniqueness before flagging a redundant non-unique index. A shared leading prefix alone isn't proof of redundancy.
- **Find:** Duplicate non-unique `BTREE` indexes matching on exact column sequence, `sub_part`, collation, and visibility.
- **Clear:** InnoDB foreign keys without a separate hand-written index, and indexes differing in prefix length, visibility, uniqueness, or trailing columns used by covering queries.

## 11. Run read-only query plans, engine, and security checks `[audit]` `#mysql-diagnostics`

Core: `#sql-invariants`, `#harden-rls-views-and-roles`, `#index-joins-and-fks`. Run these read-only queries only against an approved target to verify query plans, strict `sql_mode`, `utf8mb4` storage, and view or routine security.

Inspect the query plan and confirm strict `sql_mode` and `utf8mb4` on the active session:

```sql
explain <select_query>;
select @@session.sql_mode, @@session.character_set_client;
```

Flag any non-`InnoDB` table, non-`utf8mb4` collation, or `utf8mb3` column in the current schema:

```sql
select table_name, engine, table_collation
from information_schema.tables
where table_schema = database()
  and (engine <> 'InnoDB' or table_collation not like 'utf8mb4%');

select table_name, column_name, character_set_name
from information_schema.columns
where table_schema = database()
  and character_set_name is not null
  and character_set_name <> 'utf8mb4';
```

List views and stored routines running as `DEFINER` in the current schema:

```sql
select table_name, security_type, definer
from information_schema.views
where table_schema = database()
  and security_type = 'DEFINER';

select routine_name, routine_type, security_type, definer
from information_schema.routines
where routine_schema = database()
  and security_type = 'DEFINER';
```

- **Find:** Missing strict `sql_mode` flags, non-`InnoDB` tables, `utf8mb3` columns, and unexpected `SECURITY DEFINER` views or routines returned by `information_schema`.
- **Clear:** Strict `sql_mode` active, every app table on `InnoDB` and `utf8mb4`, and views or routines running as `INVOKER` or explicitly reviewed.
