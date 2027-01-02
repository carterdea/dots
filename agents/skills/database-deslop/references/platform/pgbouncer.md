# PgBouncer extension pack

*Verified: 2027-01-01 (PgBouncer 1.26, Supavisor, and Neon `-pooler`)*

Session-state isolation, prepared statement, and migration checks behind Postgres transaction poolers.

## 1. Scope session state to transactions behind transaction poolers `[audit]` `#transaction-mode-session-state`

Core: `#harden-rls-views-and-roles`, `#pools-errors-and-timeouts`. Behind a transaction-mode pooler (PgBouncer transaction mode, Supabase Supavisor on port 6543, and Neon `-pooler` hosts), backend connections rotate between clients on every commit or rollback, so session-scoped state leaks across requests and tenants:

```sql
-- Bad: persists on the backend connection for the next tenant
set app.tenant_id = '42';

-- Good: scoped to this transaction only
begin;
select set_config('app.tenant_id', $1::text, true);
select id, title from documents order by id desc limit 20;
commit;
```

Check which Postgres features leak across transactions and which stay safe:

- **Leaked vs. safe features:** Bare `SET` (including `SET lock_timeout`), `CREATE TEMP TABLE` without `ON COMMIT DROP`, `LISTEN`, and session `pg_advisory_lock()` outlive the transaction on the shared backend. Use `SET LOCAL`, `set_config(..., true)`, `ON COMMIT DROP` temporary tables, and `pg_advisory_xact_lock()` inside `BEGIN ... COMMIT` instead. Both `NOTIFY` and `CREATE INDEX CONCURRENTLY` work in transaction mode, whereas `LISTEN` does not.
- **Tracked parameters:** PgBouncer restores only parameters Postgres reports to clients, such as `TimeZone` and `application_name`, plus `search_path` starting in PgBouncer 1.26 on Postgres 18.
- **Find:** Bare `SET ` without `LOCAL` in request code, `pg_advisory_lock(`, `LISTEN`, and `CREATE TEMP TABLE` lacking `ON COMMIT DROP` on pooled URLs.
- **Clear:** Transaction-scoped `SET LOCAL`, `set_config(..., true)`, `ON COMMIT DROP` temp tables, `pg_advisory_xact_lock()`, and `NOTIFY`.

## 2. Match prepared statements and startup options to the pooler `[audit]` `#prepared-statements-and-startup`

Core: `#pools-errors-and-timeouts`. Match client prepared-statement settings and startup parameters to the exact pooler version and driver in front of Postgres:

- **PgBouncer 1.21+ and 1.24+:** PgBouncer tracks protocol-level named prepared statements when `max_prepared_statements > 0` (default `200` starting in 1.24, up from `0` in 1.21–1.23); manual SQL `PREPARE` statements still fail in transaction mode. Neon `-pooler` runs PgBouncer in transaction mode with protocol-level prepared statements enabled.
- **Drizzle and driver settings on port `6543` or PgBouncer < 1.21:** Only `drizzle-orm/postgres` auto-disables prepared statements on port `6543`. Both `drizzle-orm/postgres-js` (which requires explicit `{ prepare: false }` on `postgres(...)`) and `drizzle-orm/node-postgres` do not auto-disable them. For Prisma 6 on poolers without prepared-statement support, append `?pgbouncer=true` to the URL.
- **Startup parameters:** PgBouncer refuses connections sending untracked startup parameters such as `statement_timeout` or `lock_timeout` in `pg` or `postgres.js` config, and listing them in `ignore_startup_parameters` lets the connection open while silently dropping the setting. Use `SET LOCAL` inside each transaction, or `ALTER ROLE ... SET` for a role default.
- **Find:** Calls to `postgres(` (including under `drizzle-orm/postgres-js`) omitting `prepare: false` on port `6543` or PgBouncer before 1.21, Prisma 6 pooled URLs omitting `?pgbouncer=true`, and `statement_timeout` or `lock_timeout` set in pool startup config on pooled URLs.
- **Clear:** Clients setting `prepare: false` where required, `drizzle-orm/postgres` on port `6543`, PgBouncer 1.24+ with `max_prepared_statements > 0`, and `SET LOCAL` timeouts inside transactions.

## 3. Route migrations and session-bound work over direct connections `[audit]` `#direct-migration-connections`

Core: `#versioned-migrations`, `#pools-errors-and-timeouts`. Migration tools rely on session-level advisory locks and `SET lock_timeout`, which do not hold from one transaction to the next behind a transaction pooler:

- **Separate direct migration URL:** Point `prisma migrate deploy`, Prisma 8 `prisma db migrate`, Drizzle `migrate()`, `reylo migrate deploy`, Knex, and TypeORM migrations at a direct or session-mode connection (port `5432` on Supabase; the unpooled host on Neon). On Prisma 7, configure the direct migration URL in `prisma.config.ts` (`datasource.url`) rather than `schema.prisma`.
- **Session-bound workloads:** Keep `LISTEN` subscribers, held cursors, and multi-statement temporary-table ETL jobs on a direct connection rather than the transaction pooler.
- **Find:** Migration scripts, `DIRECT_URL`, `direct_url`, or Prisma 7 `prisma.config.ts` `datasource.url` pointing at port `6543` or a `-pooler` hostname.
- **Clear:** Migrations and `LISTEN` workers pointed at a direct Postgres URL (or Supabase port `5432` session pooler) while request traffic uses the transaction pooler.
