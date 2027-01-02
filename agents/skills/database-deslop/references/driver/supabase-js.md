# `supabase-js` extension pack

*Verified: 2027-01-01 (`@supabase/supabase-js` 2.x over PostgREST; Postgres)*

Transaction, RLS, decoding, and role-context checks for supabase-js and PostgREST.

## 1. Move multi-step writes into transactional RPC functions `[audit]` `#rpc-transactions`

Core: `#single-transaction-handle`. Every `.from(...)` call runs as its own HTTP request and database transaction, so sequential `await`ed writes commit independently:

```ts
// Bad: the second insert can fail after the first has committed
await supabase.from("orders").insert(order);
await supabase.from("order_items").insert(items);

// Good: execute both writes inside one Postgres RPC transaction
const { error } = await supabase.rpc("create_order_with_items", {
  p_order: order,
  p_items: items,
});
```

- **Find:** Sequential `await supabase.from(...)` writes that depend on each other atomically.
- **Clear:** Single-statement writes, or multi-step writes encapsulated in one Postgres function invoked via `supabase.rpc(...)`.

## 2. Check RLS grants and affected rows on writes and upserts `[audit]` `#rls-write-visibility`

Core: `#harden-rls-views-and-roles`, `#guarded-writes`, `#safe-upserts`. See [access-and-tenancy.md](../access-and-tenancy.md#roles-rls-views-and-definer-functions) for full RLS policy rules; on the client side, verify these PostgREST write behaviors:

- **Upsert grants:** Calling `.upsert()` runs `INSERT ... ON CONFLICT DO UPDATE`, so its conflict branch fails with an RLS error unless an `UPDATE` policy and table grant allow updating the matched row.
- **Silent zero-row writes:** Running `.update()` or `.delete()` against rows hidden by RLS returns no error and modifies zero rows. Pass `{ count: "exact" }` or chain `.select()` and assert that the expected row count changed.
- **Find:** Calls to `.upsert(` on tables lacking `UPDATE` RLS policies, and `.update(` or `.delete(` calls that ignore affected row counts.
- **Clear:** Upserts backed by matching `INSERT` and `UPDATE` policies, and updates or deletes verifying `{ count: "exact" }` or returned `.select()` rows.

## 3. Cast wide numbers to text and bound selects explicitly `[audit]` `#postgrest-values-and-limits`

Core: `#lossless-decoding`, `#bounded-keyset-pagination`. PostgREST serializes query results as JSON with silent precision loss and row limits:

- **64-bit integers and decimals:** Postgres `int8` and `numeric` arrive as JSON numbers, losing precision past `2^53 - 1` and on high-precision decimals; cast them to text (`id::text`) in a view or RPC. Values of `timestamptz` arrive as strings.
- **Silent row cap:** PostgREST's project `max-rows` limit (1,000 by default) truncates any select without `.range()` or `.limit()` without raising an error.
- **Find:** Uncast `bigint` or `numeric` columns returned through `.from(` selects, and list queries omitting `.range(` or `.limit(`.
- **Clear:** Views or RPCs casting wide numbers to text, and bounded `.range()` or `.limit()` selects with deterministic `.order()`.

## 4. Audit the effective database role, not just the client key `[audit]` `#effective-role-context`

Core: `#authorize-every-id`, `#harden-rls-views-and-roles`. Distinguish the three Postgres role contexts that PostgREST can execute under:

| Database role | How requests reach it | RLS behavior |
| --- | --- | --- |
| `anon` | Publishable or anon key with no verified user JWT | Subject to `anon` RLS policies |
| `authenticated` | Publishable or anon key carrying a valid signed-in user JWT | Subject to `authenticated` RLS policies |
| `service_role` | Secret or service-role key | Bypasses RLS completely |

Trace which authorization context actually reaches Postgres on every route rather than looking only at which key constructed the client:

- **Missing session forwarding:** Creating a server client with the anon key runs as `anon` (not `authenticated`) whenever request cookies or bearer JWTs are not forwarded or have expired.
- **Service-role paths and RPCs:** Every server route using `SUPABASE_SERVICE_ROLE_KEY` must enforce explicit tenant filters in SQL, and the key must never reach browser bundles. Revoke `EXECUTE` from `public`, `anon`, and `authenticated` on internal `SECURITY DEFINER` functions in exposed schemas.
- **Find:** Every `createClient(` call using `SUPABASE_SERVICE_ROLE_KEY`, every route importing a service-role client, server clients omitting request auth forwarding, and exposed `SECURITY DEFINER` RPCs without `REVOKE EXECUTE`.
- **Clear:** Server handlers forwarding verified user sessions under RLS, and audited admin jobs using `service_role` with explicit tenant filters and server-only imports.
