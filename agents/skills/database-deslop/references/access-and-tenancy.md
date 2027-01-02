# Access, tenancy, secrets, and raw SQL

Application authorization holds only when every query branch carries the session's user or tenant scope, secrets stay hashed, and reads project explicit columns. Load your database's dialect pack ([Postgres](dialect/postgres.md), [MySQL](dialect/mysql.md), or [SQLite](dialect/sqlite.md)) for engine-specific role, view, and RLS details.

## Contents

1. [By-id and predicate-branch authorization](#by-id-and-predicate-branch-authorization)
2. [Tenant identity](#tenant-identity)
3. [Missing filter values](#missing-filter-values)
4. [Raw SQL](#raw-sql)
5. [Secrets and explicit column projection](#secrets-and-explicit-column-projection)
6. [Composite tenant foreign keys](#composite-tenant-foreign-keys)
7. [Roles, RLS, views, and definer functions](#roles-rls-views-and-definer-functions)
8. [Schema per tenant](#schema-per-tenant)

## By-id and predicate-branch authorization

Covers `#authorize-every-id`. Any id arriving in a request path, body, or RPC input is caller-controlled. Scope lookups, updates, and deletes to the active session, authorize any tenant id the caller supplies, and verify the tenant predicate governs **every** arm of an `OR`, every branch of a `UNION`, and both sides of a tenant-local join:

```sql
-- Bad: AND binds tighter than OR, leaking editor rows across workspaces
select id from docs
where workspace_id = $1 and author_id = $2 or editor_id = $2;

-- Good: parenthesize every OR branch under the session workspace
select id from docs
where workspace_id = $1 and (author_id = $2 or editor_id = $2);
```

Authorize any client-supplied tenant id before using it in a query, and keep the authorized scope inside the final write (an earlier check doesn't freeze ownership if a concurrent transfer happens before the update):

```ts
// Authorize the team id first, then keep scope in the write
if (input.teamId) await assertTeamAdmin(ctx.user.id, input.teamId);
const credential = await prisma.credential.findFirst({
  where: {
    id: input.id,
    ...(input.teamId
      ? { teamId: input.teamId }
      : { userId: ctx.user.id }),
  },
});
```

Two adjacent surfaces can still leak scoped queries:

- **Shared caches:** A cache in front of a scoped query leaks across tenants if its key omits the tenant id. Include the tenant (and user or role for private rows) in cache keys across Redis, server caches, and CDN routes, and never return tenant-scoped responses with `Cache-Control: public`. For Next.js `'use cache'` and `unstable_cache`, see [platform/nextjs.md](platform/nextjs.md).
- **Device credentials:** Rows keyed by a device token (such as push notification endpoints) belong to whoever is signed in on that device now. Reassign the row when another user registers the same credential, and delete it on sign-out.
- **Find:** `where: { id`, `where id = $`, and `.where(eq(x.id, ...))` in updates/deletes; unparenthesized `AND ... OR ...` or `UNION` branches missing `tenant_id`; tenant fields (`teamId`, `orgId`, `workspaceId`) in input schemas; shared cache keys or `Cache-Control: public` on tenant-scoped responses; and device tokens never cleared on sign-out.
- **Clear:** Authorizing middleware verified to cover the route AND scope preserved in the final write (plus locking/versioning when ownership transfer can race), intentionally public catalogs or unguessable public share tokens, and HMAC-verified webhook endpoints.

## Tenant identity

Covers `#authorize-every-id`. Logins, slugs, and names can be renamed or transferred, so looking up a tenant by name can land on a stale row belonging to a previous owner. Match the identity provider's immutable ids at every step of the path:

```sql
-- Bad: neither name is unique, and an uninstalled account keeps its row
select r.id, r.account_id
from repos r
join accounts a on a.id = r.account_id
where r.name = $1 and a.name = $2
limit 1;

-- Good: match immutable provider ids for both repo and owner
select r.id, r.account_id
from repos r
join accounts a on a.id = r.account_id
where r.provider_id = $1 and a.provider_id = $2;
```

Matching the repository id alone isn't enough: a transferred repository keeps its id, so until its row moves to the new owner it still resolves to the old account.

- **Find:** `limit 1` or `findFirst` over `name`, `login`, `slug`, `email`, or `domain`, and OIDC claims like `repository` or `owner` used where `repository_id` and `repository_owner_id` exist.
- **Clear:** Lookups on a uniquely constrained column whose values the provider guarantees never to reuse.

## Missing filter values

Covers `#missing-filter-values`. If a scoping value is missing, the query must fail rather than widen. Each TypeScript query layer handles missing values differently:

- **Prisma:** Versions 6 and 7 drop `undefined` filters at any depth unless `strictUndefinedChecks` is on; Prisma 8 throws on `db.orm` (check `.with(...)` conditionals and `db.sql` instead). In relation filters, `{ OR: [{ userId }, { parent: { is: { teamId } } }] }` matches every row with a parent when `teamId` is `undefined`, while shorthand `{ parent: { teamId } }` vanishes from the `OR`. Verify with `log: ["query"]` when unsure.
- **Drizzle:** Drops `.where(undefined)`, and `and(undefined, undefined)` returns `undefined`.
- **MikroORM:** Strips `undefined` keys at every depth when `ignoreUndefinedInQuery: true` is set, widening updates and deletes.
- **Kysely:** Keeps `undefined`, but its immutable builders drop any `.where()` whose return value is discarded.
- **Knex:** Throws on `undefined`, but accepts `null` — `.where(col, null)` compiles to `IS NULL`.

Custom query extensions cover only the operations and nesting they check on clients that register them. Parse required scoping values before building the query:

```ts
const teamId = z.number().parse(input.teamId);
await prisma.eventType.updateMany({
  where: { teamId },
  data: { hidden: true },
});
```

Never pass a request object straight into a filter or update payload: callers control keys as well as values, letting them inject operator objects into filters (`{ apiKey: { not: "" } }`) or overwrite fields like `role` and `tenantId`.

- **Find:** Optional chaining or `?:` feeding `where:` clauses; `undefined` ternaries inside `and(...)` or `OR` arrays; `let q = db...; q.where(...)` without reassigning `q`; and `where: req.body` or `data: req.body`.
- **Clear:** Values validated as required at both compile time and runtime.

## Raw SQL

Covers `#parameterize-raw-sql`. Bind data values as parameters, and map dynamic table or column names through an explicit closed set (a `switch` or `Map` returning fixed fragments — not an arbitrary property lookup with a prototype fallback):

| Layer | Escape hatch | Safe form |
| --- | --- | --- |
| Prisma | `$queryRawUnsafe`, `$executeRawUnsafe`, `Prisma.raw(input)` | Tagged `` $queryRaw`...` `` and `Prisma.sql`, or `` db.raw.sql`...` `` on Prisma 8 (note `*Unsafe` can take separate parameter args) |
| Drizzle, Kysely | `sql.raw(...)`; in Kysely also `sql.lit(...)` | Tagged `` sql`...` ``; allowlisted `sql.identifier` (Drizzle) or `sql.ref`/`sql.table` (Kysely) |
| Knex | `` knex.raw(`... ${x}`) `` | `knex.raw('... ?', [x])` |
| TypeORM | `` manager.query(`... ${x}`) ``, `` .where(`email = '${x}'`) `` | Parameter arrays or named parameters |
| Sequelize | `` sequelize.query(`... ${x}`) `` | `replacements` or `bind` |
| `postgres.js` | `` sql.unsafe(`... ${x}`) `` | Tagged `` sql`...` `` |
| `pg`, `mysql2`, `better-sqlite3` | Interpolated string in `.query(...)` or `.prepare(...)` | `$1` or `?` with a parameter array (`mysql2` `execute` prepares; `query` formats text) |

Map a dynamic `ORDER BY` column through a closed switch returning fixed SQL fragments:

```ts
function sortColumn(input: string) {
  switch (input) {
    case "title": return sql`title`;
    default: return sql`created_at`;
  }
}
```

- **Find:** Every escape hatch in the table above, tracing each interpolated value back to its source.
- **Clear:** Interpolated constants, closed-set allowlisted identifiers, and parameterized `*Unsafe` calls whose SQL string contains no user input (list as cleared rather than flagging every escape hatch).

## Secrets and explicit column projection

Covers `#protect-secrets-and-columns`. Storing bearer tokens, session tokens, API keys, or reset tokens in plaintext turns any SQL injection, read-replica dump, or accidental response spread into full account takeover. Full-row fetches (`SELECT *` or ORM queries omitting `select`) also pull password hashes and secrets straight into API responses and break rolling deploys or index-only scans:

```sql
-- Bad: plaintext bearer token + SELECT * leaks secrets
create table api_keys (
  id bigint generated by default as identity primary key,
  user_id bigint not null references users (id),
  token text not null unique
);
select * from users where id = $1;

-- Good: SHA-256 hash for tokens (Argon2id/scrypt for passwords;
-- app AEAD for reversible OAuth tokens) + explicit column projection
create table api_keys (
  id bigint generated by default as identity primary key,
  user_id bigint not null references users (id),
  key_prefix text not null,
  token_hash bytea not null unique
);
select id, email, display_name from users where id = $1;
```

- **Lookup indexes on hashes vs. ciphertext:** Indexing a deterministic SHA-256 `token_hash` column (`UNIQUE (token_hash)`) is right for bearer-token lookup; never index randomized AEAD ciphertext, which has no equality semantics.
- **Find:** Plaintext `token`, `api_key`, `secret`, `refresh_token`, or `reset_code` columns; `SELECT *` or ORM queries without `select`/`columns` on tables holding credentials, PII, or large blobs returned to callers.
- **Clear:** Deterministic SHA-256 hashes of high-entropy tokens, Argon2id/scrypt password hashes, app-encrypted AEAD blobs with distinct key management, and internal queries mapped through an explicit response serializer before leaving the server.

## Composite tenant foreign keys

Covers `#composite-tenant-fks`. Query filters restrict reads, but a single-column foreign key still allows a child row in tenant 1 to point at a parent row in tenant 2. Include `tenant_id` in both the parent's unique key and the child's foreign key:

```sql
create table projects (
  id bigint generated by default as identity primary key,
  tenant_id bigint not null references tenants (id),
  name text not null,
  unique (tenant_id, id)
);

create table tasks (
  id bigint generated by default as identity primary key,
  tenant_id bigint not null references tenants (id),
  project_id bigint not null,
  title text not null,
  foreign key (tenant_id, project_id)
    references projects (tenant_id, id) on delete cascade
);
```

- **Nullable parent columns:** Plain `ON DELETE SET NULL` on `(tenant_id, project_id)` tries to null `tenant_id` too and fails `NOT NULL`. On Postgres 15+, use `ON DELETE SET NULL (project_id)`; otherwise use `RESTRICT` or `CASCADE`.
- **Per-user ownership:** The same composite pattern enforces user ownership, as in `foreign key (session_id, user_id) references chat_sessions (id, user_id)`.
- **Existing schemas:** Apply strictly to new tables in diffs; on existing multi-tenant schemas, report missing composite tenant FKs **once as a schema-wide `(lead)`** (elevated to `(confirmed)` only alongside an unscoped `#authorize-every-id` endpoint).
- **Find:** New child tables carrying `tenant_id` (`account_id`, `org_id`) whose parent foreign key omits it, and join tables between tenant-scoped parents missing `tenant_id`.
- **Clear:** Deliberate snapshots meant to survive a transfer, such as a billing record preserving who paid (`#single-source-of-truth`).

## Roles, RLS, views, and definer functions

Covers `#harden-rls-views-and-roles`. Separate runtime application connections from migration/DDL ownership so SQL injection, runaway ORM syncs, or compromised workers cannot `DROP TABLE`, `TRUNCATE`, or `ALTER ROLE`:

```sql
-- Dedicated runtime role with DML only (no DDL, superuser, or BYPASSRLS)
create role app_runtime login password '...'
  nosuperuser nocreatedb nocreaterole nobypassrls;
grant usage on schema public to app_runtime;
grant select, insert, update, delete
  on all tables in schema public to app_runtime;
```

Evaluate effective reachability (exposed schemas, views, RPCs), grants, and policies together:

- **Postgres RLS, views, and `SECURITY DEFINER`:** See [dialect/postgres.md](dialect/postgres.md) for `FORCE ROW LEVEL SECURITY`, `WITH CHECK` on public-read `FOR ALL` policies, `NULLIF(current_setting(...), '')`, `security_invoker = true` `[PG15+]`, and `SECURITY DEFINER` `search_path = ''`.
- **MySQL views and routines:** Check `SQL SECURITY INVOKER` vs. `DEFINER` on views and stored routines ([dialect/mysql.md](dialect/mysql.md)).
- **Supabase and PostgREST:** Check which authorization context (`anon`, `authenticated`, or `service_role`) actually reaches the database, inspect `pg_default_acl` on `public`, revoke `EXECUTE` from `public`/`anon`/`authenticated` on `SECURITY DEFINER` RPCs in exposed schemas, and match every `.from(t)` write against policies on `t` ([driver/supabase-js.md](driver/supabase-js.md)).
- **Find:** Runtime connections using `postgres`/`root` or the migration owner (report once as a stack-wide `(lead)`), RLS tables missing `FORCE` or safe `WITH CHECK`, and `SECURITY DEFINER` routines lacking locked-down privileges.
- **Clear:** Separate runtime DML and migration roles, server-only non-RLS architectures with verified app-layer scoping, and properly locked-down RLS/views/definer functions.

## Schema per tenant

Isolating tenants into separate schemas shifts tenancy from `WHERE` clauses onto `search_path`:

- **Schema naming:** Derive schema names from immutable tenant ids, never renameable slugs (`#authorize-every-id`), and never build schema names or `search_path` from request data (`#parameterize-raw-sql`).
- **Shared schemas:** A shared schema holding users, billing, or metadata still needs every row-level rule above. Writes spanning the shared schema and a tenant schema are still one unit of work (`#single-transaction-handle`), even across separate pools.
- **DDL and catalog scale:** Migrations acquire locks once per tenant schema, and catalog queries over all schemas grow with tenant count.
- **Find:** `search_path` or `SET SCHEMA` built from request values, slug-based schema names, and cross-schema writes split across two clients.
- **Clear:** Fixed immutable tenant-id schema mapping validated against a catalog or allowlist.
