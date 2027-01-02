# MikroORM extension pack

*Verified: 2027-01-01 (MikroORM 6.6, with 5.x differences noted; Postgres, MySQL, and SQLite)*

Configuration, entity manager, optimistic lock, and migration checks for MikroORM.

## 1. Audit query, flush, and `loadStrategy` settings first `[audit]` `#query-flush-and-load-strategy`

Core: `#missing-filter-values`, `#single-transaction-handle`, `#accurate-joins-and-aggregates`. Read the ORM configuration first, because these settings change what queries and flushes do:

- **Dropped `undefined` filters:** Setting `ignoreUndefinedInQuery: true` drops `undefined` filter keys at every depth across `find`, `count`, `nativeUpdate`, `nativeDelete`, and `qb.where`. If an update or delete helper attaches `WHERE` only when filters remain, a missing scope mutates the whole table.
- **Non-atomic flushes:** Setting `implicitTransactions: false` makes multi-statement `flush()` calls outside an explicit transaction non-atomic.
- **Relation loading strategy:** The `loadStrategy` setting defaults to `LoadStrategy.JOINED` in 6.x (and `LoadStrategy.SELECT_IN` in 5.x), which multiplies rows on sibling to-many `populate` calls. Switch to `LoadStrategy.BALANCED` (joins to-one relations while loading to-many relations separately) or `LoadStrategy.SELECT_IN`.
- **Find:** `ignoreUndefinedInQuery: true`, `implicitTransactions: false`, and sibling to-many `populate` calls running under default `LoadStrategy.JOINED` in 6.x.
- **Clear:** Default `ignoreUndefinedInQuery: false` and `implicitTransactions: true`, and `LoadStrategy.BALANCED` or `LoadStrategy.SELECT_IN` for sibling to-many loads.

## 2. Fork one `EntityManager` per request and route writes through `txEm` `[audit]` `#entity-manager-scope`

Core: `#single-transaction-handle`, `#eliminate-n-plus-one`. Fork one EntityManager per request with `RequestContext.create()` or `orm.em.fork()`, and route every transactional write through the callback manager:

```ts
// Fork per request and pass txEm through transactional writes
await RequestContext.create(orm.em, async () => {
  await orm.em.transactional(async (txEm) => {
    const order = await txEm.findOneOrFail(Order, id);
    order.status = "paid";
  });
});
```

MikroORM 5 and later refuse direct calls on the root `orm.em` unless `allowGlobalContext: true` is set. Enabling `allowGlobalContext: true` in production shares one identity map across concurrent requests, leaking tracked entities and flushes between them.

- **Find:** `allowGlobalContext: true`, the outer `em` used inside an `em.transactional` callback, and `await em.flush()` inside a `for` loop (one round trip and partial commit per iteration).
- **Clear:** Calls on `orm.em` inside a request path wrapped by `RequestContext` middleware, per-request `orm.em.fork()` handles, and transactional calls routed through `txEm`.

## 3. Pass the client's `lockVersion` on optimistic writes `[audit]` `#optimistic-lock-version`

Core: `#guarded-writes`. Neither `@Property({ version: true })` nor `concurrencyCheck: true` catches a stale client payload unless the update checks the version the client actually read:

- **Optimistic lock check:** Verify the client's version with `em.findOne(Entity, id, { lockMode: LockMode.OPTIMISTIC, lockVersion })`, or run a conditional `UPDATE ... WHERE version = ?` and assert one row changed.
- **Find:** Entities with `@Property({ version: true })` or `concurrencyCheck: true` updated from client payloads without checking the client's version.
- **Clear:** Updates guarded by `LockMode.OPTIMISTIC` with the client-supplied `lockVersion`, or conditional SQL/native updates verifying the affected row count.

## 4. Disable production `updateSchema()` and configure migrator transactions `[audit]` `#migrations-and-schema-sync`

Core: `#custom-sql-migrations`, `#non-blocking-ddl`, `#versioned-migrations`. Check boot-time schema sync, migrator transaction wrapping, and entity constraints:

- **Boot-time sync:** Never run `orm.schema.updateSchema()` on a production startup path; it alters the live schema from entity definitions on every boot.
- **Migrator transactions:** The migrator defaults to one transaction around all pending migrations (`allOrNothing: true`), or one per file with `allOrNothing: false`. A migration returning `isTransactional(): false` runs on a separate connection outside the batch; ship `CONCURRENTLY` migrations alone or set `allOrNothing: false`. The migrator takes no lock, so concurrent deploys can collide ([migrations-and-ddl.md](../migrations-and-ddl.md#how-each-tool-runs-migrations)).
- **Entity constraints:** Declare `@Check(...)` and `@Property({ generated: ... })` on entities when a repository forbids hand-written SQL migrations.
- **Find:** Calls to `orm.schema.updateSchema()` on app boot paths, `CREATE INDEX CONCURRENTLY` migrations without `isTransactional(): false`, and unserialized multi-replica migration runs.
- **Clear:** `updateSchema()` confined to test helpers, `CONCURRENTLY` migrations returning `isTransactional(): false` shipped alone or with `allOrNothing: false`, and single-step or advisory-locked deploy runs.
