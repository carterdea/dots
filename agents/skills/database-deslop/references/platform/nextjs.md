# Next.js extension pack

*Verified: 2027-01-01 (App Router, `'use cache'`, `unstable_cache`, and `after()`)*

Tenant-safe server caching, HTTP cache headers, and post-response checks for Next.js apps.

## 1. Isolate tenant and user entries in `'use cache'` and `unstable_cache` `[audit]` `#tenant-scoped-caches`

Core: `#authorize-every-id`. A properly scoped SQL query still leaks across tenants or users when a shared Next.js server cache omits identity from its cache key:

```ts
// Bad: closure captures tenantId with zero cached-function arguments,
// so keyParts omits tenantId (a tenant tag alone does not isolate)
const getRecentInvoices = (tenantId: string) =>
  unstable_cache(
    () =>
      db
        .select()
        .from(invoices)
        .where(eq(invoices.tenantId, tenantId)),
    ["recent-invoices"],
    { tags: [`invoices:${tenantId}`] },
  )();

// Good ('use cache' with cacheComponents: true): read session outside,
// pass tenantId (and userId for private rows) as explicit arguments
import { cacheTag } from "next/cache";

export async function getRecentInvoices(tenantId: string) {
  "use cache";
  cacheTag(`invoices:${tenantId}`);
  return db
    .select()
    .from(invoices)
    .where(eq(invoices.tenantId, tenantId));
}
```

Keep cache identity distinct from invalidation tags and verify intra-tenant isolation:

- **Cache identity vs. invalidation tags:** Next.js `unstable_cache` already incorporates the cached function's serialized arguments into its cache key, so passing `tenantId` as an explicit function argument isolates entries without duplicating it in both `keyParts` and `tags`. By contrast, putting `tenantId` only in `tags` does **not** isolate entries (tags govern invalidation, not lookup), while a shared coarse tag over-evicts without leaking data.
- **Shared vs. private `'use cache'`:** Next.js forbids calling `cookies()` or `headers()` inside shared `'use cache'`. Read session identity outside and pass `tenantId` (plus `userId` or role for user-private rows) as arguments, scoping `cacheTag(...)` to the tenant. Use `'use cache: private'` when reading `cookies()` or `headers()` directly, which skips cross-request server caching in production.
- **Intra-tenant testing:** Test cached reads with two users inside the same tenant as well as across two different tenants so owner- or role-scoped queries cannot leak within a tenant.
- **Find:** Calls to `unstable_cache(` capturing `tenantId` or `userId` in a closure without passing them as function arguments or `keyParts`, `'use cache'` functions omitting `userId` or role on user-private queries, and tenant-scoped caches relying on `tags` alone for isolation.
- **Clear:** Cached global public data (such as public catalog pages), `'use cache: private'` reads, and cached functions taking explicit `tenantId` (and `userId`/role when private) arguments.

## 2. Keep authenticated Route Handlers out of shared HTTP caches `[audit]` `#route-handler-cache-headers`

Core: `#authorize-every-id`. Next.js server caches are separate from browser, CDN, and reverse-proxy HTTP caches:

- **Private responses:** Never return tenant- or user-scoped Route Handler responses with `Cache-Control: public` or `s-maxage`. Send `Cache-Control: private, no-store` for authenticated data.
- **Global header rules:** Check `next.config` `headers()` and middleware for wildcard patterns like `/api/:path*` that attach shared `s-maxage` headers to authenticated routes.
- **Find:** Responses setting `Cache-Control` with `public` or `s-maxage` on authenticated Route Handlers, server routes, or broad `next.config` header rules.
- **Clear:** Authenticated routes returning `Cache-Control: private, no-store`, and `public`/`s-maxage` headers restricted to unauthenticated public endpoints.

## 3. Defer `after()` past commit and cache dev pools on `globalThis` `[audit]` `#after-and-dev-pools`

Core: `#post-commit-side-effects`, `#pools-errors-and-timeouts`. Check post-response callbacks and development hot-reload pool handling:

- **Post-response `after()`:** Calling `after()` from `next/server` runs work after the response finishes without blocking the client. Invoke `after()` only after the database transaction commits, and never rely on it for required writes or one-time token consumption.
- **Hot-reload singletons:** Next.js development HMR re-evaluates module scope on edits, so store the singleton `Pool`, `PrismaClient`, or Drizzle client on `globalThis` so reloads do not exhaust connections.
- **Find:** Calls to `after(` inside a transaction callback or deleting spent tokens, and module-scope database clients without a `globalThis` singleton cache in development.
- **Clear:** Post-commit `after()` calls for non-critical logging or webhooks, and singletons cached on `globalThis` outside production.
