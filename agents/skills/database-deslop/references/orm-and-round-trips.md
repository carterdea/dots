# Round trips, join accuracy, and single-statement SQL

Slow endpoints issue query counts that grow with data size, and flat sibling joins silently falsify totals even on tiny tables. Two or three constant queries are fine — don't merge them at the cost of a worse query plan or inconsistent snapshot. Load your dialect pack ([Postgres](dialect/postgres.md), [MySQL](dialect/mysql.md), or [SQLite](dialect/sqlite.md)) for engine-specific array and JSON helpers.

## Contents

1. [Round trips that grow with data](#round-trips-that-grow-with-data)
2. [Sibling joins, outer-join counts, and `DISTINCT` masks](#sibling-joins-outer-join-counts-and-distinct-masks)
3. [Single-statement replacements](#single-statement-replacements)

## Round trips that grow with data

Covers `#eliminate-n-plus-one`. Keep query counts constant as result sets grow:

- **N+1 reads:** Replace `for` loops, `Promise.all(ids.map(findOne))`, and per-item GraphQL/tRPC resolvers with a bounded eager load or set query (`WHERE id = ANY($1)`).
- **Per-row write loops:** Collapse loops into `createMany`, `bulkCreate`, multi-row `.values()`, `UNNEST`, or `jsonb_to_recordset` (chunked below bind-parameter ceilings per `#chunked-bulk-writes`), noting any per-row ORM hooks the batch skips.
- **In-memory filtering:** Push `WHERE`, `ORDER BY`, `LIMIT`, and aggregates into SQL instead of pulling whole tables into JS, and stream multi-megabyte exports.
- **CI query-count checks:** Add a per-endpoint SQL query-count assertion in integration tests (for example, seeding 2 items vs. 20 items and asserting identical SQL query count) so N+1 regressions fail CI before production.
- **Snapshot consistency when splitting:** Splitting one query into two reads can observe two different snapshots even inside a Postgres `READ COMMITTED` transaction — keep a single statement or `REPEATABLE READ` snapshot only when the response requires exact cross-table agreement.
- **Find:** `await`ed queries inside `for`, `forEach`, `map`, or resolvers, and `.filter(`, `.sort(`, or `.length` over queries missing `where` or `limit`.
- **Clear:** Verified batched eager loads (confirm the ORM's relation strategy — Prisma 6–7 `include` uses `IN` or joins depending on `relationLoadStrategy`, Prisma 8 loads relations in one statement, Drizzle `with` uses lateral subqueries), loops over small constant lists (such as configured providers), and per-row writes coupled to per-row external API calls.

## Sibling joins, outer-join counts, and `DISTINCT` masks

Covers `#accurate-joins-and-aggregates`. Joining two to-many relations of the same parent in one flat `LEFT JOIN` multiplies rows (2 charges of 5 × 3 parcels turns a total of 10 into 30, and distinct sums wrongly return 5). It also causes Cartesian fan-out in TypeORM default multi-relation joins, Sequelize `hasMany` without `separate: true`, and MikroORM joined loading:

```sql
-- Bad: aggregates charge x parcel pairs (triples total from 10 to 30!)
select o.id, sum(c.amount_minor) as paid, count(p.id) as parcels
from orders o
left join charges c on c.order_id = o.id
left join parcels p on p.order_id = o.id
group by o.id;

-- Good: aggregate each relation independently at the requested grain
select
  o.id,
  (select coalesce(sum(c.amount_minor), 0)
   from charges c where c.order_id = o.id) as paid,
  (select count(*)
   from parcels p where p.order_id = o.id) as parcels
from orders o;
```

Watch two closely related join bugs:

- **Outer-join `COUNT(*)` and filter placement:** `COUNT(*)` over a `LEFT JOIN` returns `1` for parents with zero children — count a non-null child key (`COUNT(p.id)`). Put child-only filters in the `ON` clause when unmatched parents must survive (putting them in `WHERE` turns the outer join into an inner join).
- **`SELECT DISTINCT` hiding a fan-out join:** Slapping `SELECT DISTINCT` onto a parent query after joining a one-to-many child table hides an O(N×M) intermediate fan-out and breaks sibling aggregates. Replace it with `WHERE EXISTS (...)`:

```sql
-- Bad: DISTINCT hides a 1:N join explosion
select distinct u.id, u.email
from users u
join orders o on o.user_id = u.id
where o.status = 'paid';

-- Good: semi-join stops at the first matching order
select u.id, u.email
from users u
where exists (
  select 1 from orders o
  where o.user_id = u.id and o.status = 'paid'
);
```

- **Find:** Two or more to-many relations joined in one query or ORM call, `SUM`/`COUNT` over joined child tables, `COUNT(*)` on a `LEFT JOIN`, and `SELECT DISTINCT` over a `JOIN` where no child columns are projected.
- **Clear:** Intentional pair rows, pre-aggregated subqueries or `LATERAL` joins, and `COUNT(child.id)` on a single to-many outer join.

## Single-statement replacements

When a loop or read-modify-write fits cleanly into SQL without hurting the plan, use these patterns (see [dialect/postgres.md](dialect/postgres.md), [dialect/mysql.md](dialect/mysql.md), and [dialect/sqlite.md](dialect/sqlite.md) for dialect syntax).

### Several counts in one pass

Combine counts only when they scan the same table (two selective index lookups beat one full scan):

```sql
-- Postgres / SQLite 3.30+: filtered aggregates
select
  count(*) filter (where published and created_at >= $1) as new_published,
  count(*) filter (where not published) as drafts
from posts;
```

On MySQL (which lacks `FILTER`), use `CAST(COALESCE(SUM(cond), 0) AS SIGNED)` for boolean counts, or `SUM(CASE WHEN cond THEN amount END)` for filtered sums with explicit empty-set handling.

### Filling empty columns without clobbering concurrent writes

Guard `COALESCE` fills with a null check so already-populated rows aren't rewritten:

```sql
update orders
set
  ships_on = coalesce(ships_on, $1),
  receipt = coalesce(receipt, $2)
where id = $3
  and (ships_on is null or receipt is null)
returning id, ships_on, receipt;
```

### Validated list membership without cache churn

Avoid generating variable-length `IN` lists (which bust prepared-statement caches and hit parameter limits) and avoid joining directly against unpacked arrays (where duplicate inputs multiply rows). Always validate every ID in the list before binding, since SQLite's integer cast silently converts `'12box'` to 12, `'bad'` to 0, and overflowing decimals to signed 64-bit max:

```sql
-- Postgres: one validated bigint[] parameter; duplicates don't multiply
select id, email from users where id = any($1::bigint[]);

-- MySQL 8+: one validated JSON array parameter
select u.id, u.email
from users u
where u.id in (
  select ids.id
  from json_table(?, '$[*]' columns (id bigint path '$')) as ids
);

-- SQLite: validate integer list in JS before binding one JSON array
select u.id, u.email
from users u
where u.id in (
  select cast(ids.value as integer)
  from json_each(?1) as ids
);
```
