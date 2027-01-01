# Supabase project operations

Dash Express uses Supabase for its database and backend services. The existing hosted project remains production. Local Supabase is the only authorised development database environment while the app remains on the Free plan.

## Current state

- The active hosted project has no recorded migration history.
- Historical SQL files remain at the repository root and are not a safe migration sequence.
- A read-only production audit is recorded in [docs/database-audit-2027-01-01.md](../docs/database-audit-2027-01-01.md).
- Generated public-schema TypeScript definitions are in [src/integrations/supabase/database.types.ts](../src/integrations/supabase/database.types.ts).
- `config.jsonc` configures a local PostgreSQL 17 stack, disables seeding, and mirrors the two production Storage bucket definitions.
- `migrations/20270101000000_production_schema_baseline.sql` is a schema-only baseline generated from live PostgreSQL catalogs. It recreates application tables, constraints, indexes, enums, functions, triggers, grants, default privileges and RLS policies, including the custom Auth trigger and Storage object policies. It contains no production rows or uploaded files.
- `tests/production_schema_baseline.test.sql` checks the restored object counts and Storage bucket configuration with pgTAP.
- `migrations/20270102000000_atomic_delivery_quote_order.sql` adds private versioned delivery pricing, short-lived single-use quote persistence, store pickup-coordinate verification and audit history, order-level immutable route/address snapshots, and a trusted atomic EFT quote-consumption function. It adds no active pricing policy; commercial base/per-kilometre rates must be approved before quoting can be enabled.
- Existing store coordinates are intentionally left unverified. An administrator must verify pickup coordinates before a store can issue road-distance quotes. Changing coordinates automatically invalidates the verification and increments the location version.
- The new quote/order RPCs are service-role-only. They are not yet wired to a deployed Edge Function or customer checkout UI; do not enable production quoting until that integration and its end-to-end tests are complete.
- The baseline is for a fresh local stack only. Never push it to the existing production project, where these objects already exist.

## Production-derived local schema baseline

The local baseline was generated from read-only PostgreSQL catalog queries against the active project. It captures the application schemas plus the custom Auth trigger and Storage object policies. It is not a complete platform backup or a byte-for-byte `pg_dump` replacement. The optional guarded export helper remains available for independent canonical verification:

```sh
bash scripts/export-live-schema.sh
```

The helper:
- Requires Supabase CLI 3.4.0 or later and Node.js.
- Prompts for the direct PostgreSQL connection string with hidden input. It accepts only the direct database host for the audited project reference.
- Runs `supabase db dump --schema public,private --remote="$URL"`. This is a read-only dump; it does not link the CLI project, run migrations, or change the hosted database.
- Uses the CLI's default schema-only mode. It does not request table data or custom roles.
- Writes the export under `supabase/audit/exports/`, a Git-ignored directory. Treat the SQL as sensitive because function bodies, policies and grants may be included.

Do not paste the connection string, database password or raw export into chat. Keep the file on your computer and inspect/reconcile it locally. The export is deliberately limited to the application `public` and `private` schemas.

**Important coverage limitation:** Supabase CLI excludes managed schemas such as `auth`, `storage`, and extension-created schemas; the default dump also excludes custom roles. The export is therefore not a complete backup or a complete platform configuration snapshot. Auth settings, database roles, Storage service internals and other platform-managed settings must be reconciled separately. The local baseline separately recreates the two bucket definitions and six application Storage policies. The `supabase_admin` default ACLs are platform-specific and are documented but not replayed; local migrations execute as `postgres`, whose public-schema defaults are recreated. Never restore this export into production or treat it as a migration without review.

## Local development

Requirements:
- Docker Desktop or another supported Docker runtime.
- Supabase CLI 3.4.0 or later (the current JSONC config format is supported from CLI 3.4.0).
- Node.js and pnpm requirements from the repository root README.

Start only the local stack:

```sh
supabase start
supabase status
```

Copy `.env.example` to `.env.local`. Set `VITE_SUPABASE_URL` and `VITE_SUPABASE_KEY` to the local API URL and local anon/publishable key reported by the local stack. Then run:

```sh
pnpm dev
```

The Vite development server refuses to start without explicit localhost Supabase credentials. This prevents local browser testing from silently connecting to the hosted production database. `.env.local` is ignored by Git. A normal production build retains the current hosted project configuration by default, with explicit build environment values taking precedence; do not use `pnpm preview` as a substitute for local Supabase development.

Run the database regression tests after rebuilding:

```sh
supabase test db
```

The same rebuild and test sequence runs in GitHub Actions. Stop the local stack when finished:

```sh
supabase stop
```

Do not copy production customer, address, order, payment, identity, driver-document or merchant-document data into local development. Use synthetic fixtures only.

## Remote safety

- Do not run `supabase link`, `supabase db push --remote`, `supabase migration up --remote`, or any other hosted-target command as part of ordinary development.
- Do not use the hosted production database for experimental DDL, test orders or migration iteration.
- No paid hosted Supabase branch, project, upgrade or third-party service is authorised.
- Supabase CLI v3 targets the local stack by default, but hosted-target flags can still direct commands to a remote project. Check every command target before execution.

## Migration rules

1. Do not run root-level historical SQL files against production as a batch.
2. The production-derived baseline is a catalog reconstruction, not a verified full backup or a canonical pg_dump. Validate it by rebuilding a fresh local stack and running the database tests; reconcile managed platform configuration separately.
3. Do not copy production data. Create only synthetic fixtures after the baseline passes.
4. All subsequent schema changes must be versioned under `supabase/migrations/`.
5. Never push the baseline migration to the existing production project. Establish production migration history separately after a reviewed schema comparison.
6. Test migrations against the local stack before any production release.
7. Keep production secrets out of Git and browser bundles.
8. Review RLS, grants, default privileges, SECURITY DEFINER functions, triggers and RPC contracts in every security-sensitive change.

## Audit SQL

`audit/production-audit.sql` contains read-only catalog queries for repeatable inspection. Run it with a read-only database role where possible. Its output may include function definitions and policy expressions; treat those outputs as internal project information.
