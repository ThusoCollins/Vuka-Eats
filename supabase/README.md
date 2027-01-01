# Supabase project operations

Dash Express uses Supabase for its database and backend services. The existing hosted project remains production. Local Supabase is the only authorised development database environment while the app remains on the Free plan.

## Current state

- The active hosted project has no recorded migration history.
- Historical SQL files remain at the repository root and are not a safe migration sequence.
- A read-only production audit is recorded in [docs/database-audit-2027-01-01.md](../docs/database-audit-2027-01-01.md).
- Generated public-schema TypeScript definitions are in [src/integrations/supabase/database.types.ts](../src/integrations/supabase/database.types.ts).
- `config.jsonc` configures a local PostgreSQL 17 stack and deliberately disables seeding until synthetic fixtures and a reconciled schema baseline are ready.
- The local stack is not yet a faithful copy of production: no baseline migration has been committed. Do not use it for full application workflow tests until that baseline and synthetic seed data exist.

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

The Vite development server refuses to start without explicit localhost Supabase credentials. This prevents local browser testing from silently connecting to the hosted production database. `.env.local` is ignored by Git. A normal production build retains the hosted project configuration unless explicit build environment values override it; do not use `pnpm preview` as a substitute for local Supabase development.

Stop the local stack when finished:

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
2. Do not create a baseline until a canonical live schema export has been reconciled with historical SQL and current application contracts.
3. Once reconciled, establish a reviewed baseline migration and synthetic local seed data.
4. All subsequent schema changes must be versioned under `supabase/migrations/`.
5. Test migrations against the local stack before any production release.
6. Keep production secrets out of Git and browser bundles.
7. Review RLS, grants, default privileges, SECURITY DEFINER functions, triggers and RPC contracts in every security-sensitive change.

## Audit SQL

`audit/production-audit.sql` contains read-only catalog queries for repeatable inspection. Run it with a read-only database role where possible. Its output may include function definitions and policy expressions; treat those outputs as internal project information.
