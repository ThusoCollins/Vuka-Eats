# Supabase project operations

The application currently connects to the active Vuka Eats Supabase project. Production database changes are intentionally not automated from this repository yet.

## Current state

- Historical SQL files remain at the repository root.
- A read-only production audit is recorded in [docs/database-audit-2027-01-01.md](../docs/database-audit-2027-01-01.md).
- Generated public-schema TypeScript definitions are in [src/integrations/supabase/database.types.ts](../src/integrations/supabase/database.types.ts).
- The live project has no recorded Supabase migration history, so a baseline and migration directory must not be fabricated from filenames alone.

## Rules

1. Do not run root-level historical SQL files against production as a batch.
2. Do not create a baseline until a canonical live schema dump has been reconciled with the historical SQL and current application contracts.
3. All future schema changes must be versioned under `supabase/migrations/` after the baseline is safely established.
4. Test migrations against a disposable or staging database before production.
5. Keep production secrets out of Git and browser bundles.
6. Review RLS, grants, SECURITY DEFINER functions, triggers and RPC contracts in every security-sensitive change.

## Audit SQL

`audit/production-audit.sql` contains read-only catalog queries for repeatable inspection. Run it with a read-only database role where possible. Its output may include function definitions and policy expressions; treat those outputs as internal project information.
