# Sequelize extension pack

*Verified: 2027-01-01 (Sequelize 6.37 and `sequelize-typescript` 2; Postgres, MySQL, and SQLite)*

Transaction, raw SQL, relation loading, migration, and decoding checks for Sequelize.

## 1. Pass `transaction` on every call and keep retries outside transactions `[audit]` `#transactions-and-retries`

Core: `#single-transaction-handle`, `#safe-retries-and-idempotency`. Check whether `Sequelize.useCLS(namespace)` is configured before auditing transaction calls:

- **Transaction propagation:** Without CLS, every query inside `sequelize.transaction(async (t) => ...)` must pass `{ transaction: t }` or it runs outside the transaction. With CLS, managed callbacks propagate `t` automatically, whereas unmanaged `const t = await sequelize.transaction()` calls and async flows that drop CLS context do not.
- **Statement-level retries:** Sequelize's global `retry` option retries a single statement even inside an aborted Postgres transaction, causing every retry to fail with `25P02`. Retry whole transactions on `40P01` and `40001`, and keep statement retries for autocommit queries.
- **Find:** `sequelize.transaction(` callbacks missing `transaction:`, unmanaged transactions under CLS, and global `retry:` options.
- **Clear:** Managed transactions with `{ transaction: t }` on every query (or verified CLS propagation across managed callbacks), and whole-transaction retry wrappers on serialization or deadlock errors.

## 2. Bind raw SQL parameters and back `findOrCreate` with `UNIQUE` `[audit]` `#raw-sql-and-find-or-create`

Core: `#parameterize-raw-sql`, `#safe-upserts`. Avoid string interpolation in raw queries and unconstrained concurrency on `findOrCreate`:

- **Raw SQL:** Calls to `sequelize.query("... " + input)` and `Sequelize.literal(input)` splice input straight into SQL. Bind values with `replacements` or `bind`, and allowlist dynamic identifiers.
- **Concurrent `findOrCreate`:** A `findOrCreate` call is safe under concurrency only when a `UNIQUE` constraint covers its `where:` columns (it catches `UniqueConstraintError` and re-reads). Without `{ transaction }` or CLS, it opens its own transaction and takes a second connection if called inside an outer one.
- **Find:** Concatenated or interpolated strings in `sequelize.query(` or `Sequelize.literal(`, and `findOrCreate(` calls lacking a backing `UNIQUE` constraint or outer `transaction` option.
- **Clear:** Parameterized `replacements` or `bind` calls with allowlisted identifiers, and `findOrCreate` backed by a matching `UNIQUE` constraint and the active transaction handle.

## 3. Set `separate: true` on sibling `hasMany` includes `[audit]` `#separate-has-many-includes`

Core: `#accurate-joins-and-aggregates`. Joining two or more sibling `hasMany` associations in one `findAll` query multiplies rows into a Cartesian product. Set `separate: true` on `hasMany` includes so Sequelize loads each collection in its own query:

```ts
// Set separate: true on hasMany includes to avoid Cartesian joins
const orders = await Order.findAll({
  include: [
    { model: OrderItem, separate: true },
    { model: Shipment, separate: true },
  ],
});
```

- **Find:** `findAll(` or `findOne(` calls with multiple sibling `hasMany` models in `include:` lacking `separate: true`.
- **Clear:** Sibling `hasMany` includes with `separate: true`, or single-to-one `belongsTo` and `hasOne` joins.

## 4. Ban production `sync()` and wrap migrations explicitly `[audit]` `#migrations-and-rolling-deploys`

Core: `#non-blocking-ddl`, `#expand-and-contract`, `#versioned-migrations`. Keep runtime schema sync strictly in test helpers, and run versioned production migrations with explicit transaction control:

- **Schema sync:** Keep `sequelize.sync({ alter: true })` and `sequelize.sync({ force: true })` strictly in test helpers; production deploys run versioned migrations via `umzug` or `sequelize-cli`.
- **Transactions and locks:** Neither `umzug` nor `sequelize-cli` wraps `up()` in a transaction or takes a migration lock ([migrations-and-ddl.md](../migrations-and-ddl.md#how-each-tool-runs-migrations)). Wrap atomic DDL in `queryInterface.sequelize.transaction(...)`, run `CREATE INDEX CONCURRENTLY` outside it, and serialize concurrent deploys.
- **Column drops:** Sequelize selects every mapped model attribute by name, so dropping a column in the same release that removes its attribute breaks rolling deploys. Remove the attribute one release first.
- **Find:** `sequelize.sync(` in app boot or deploy paths, multi-statement `up()` migrations without `queryInterface.sequelize.transaction(`, and `removeColumn` paired with model attribute removal in one release.
- **Clear:** `sync()` restricted to test setup, explicit transaction wrapping around atomic DDL (with concurrent indexes outside), serialized deploy runs, and multi-release column removal.

## 5. Trace `pg` parser overrides and nested JSON index expressions `[audit]` `#decoding-and-json-indexes`

Core: `#lossless-decoding`, `#index-usable-predicates`. Sequelize overrides `pg`'s parsers only for types it maps explicitly, and compiles nested JSON filters to text-extraction paths:

- **Type parsers:** Sequelize returns `DATE` and `NUMERIC` as strings, while unmapped types fall through to `pg-types` globals (`int8` as strings, `timestamptz` as `Date`). A global `pg.types.setTypeParser` still affects unmapped types.
- **Nested JSON indexes:** A nested JSON `where` compiles to `(col #>> '{a,b}')`, so index that expression rather than `col -> 'a'`.
- **Find:** Global `pg.types.setTypeParser` calls assumed to be isolated from Sequelize, `Number()` coercion on `int8` or `NUMERIC` strings, and indexes on `col -> 'a'` meant to serve nested JSON `where` clauses.
- **Clear:** Explicit string handling for `int8` and `NUMERIC`, audited global `pg-types` parsers on unmapped types, and expression indexes matching `(col #>> '{a,b}')`.
