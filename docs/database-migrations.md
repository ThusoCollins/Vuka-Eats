# Database migration policy

The repository contains the initial schema and numerous feature SQL files at the repository root. Their filenames do not establish a safe execution order or prove which changes were applied to production.

## Verified production state (2027-01-01)

A read-only audit of the active Vuka Eats Supabase project found:

- The Supabase migration listing is empty.
- No `supabase_migrations` schema was present in the database.
- The repository does not yet contain a `supabase/migrations/` directory.
- The live database nevertheless contains the current marketplace structures, role-exclusivity triggers, merchant store-limit enforcement, delivery-radius enforcement and financial-ledger triggers.

This is a migration-governance gap, not evidence that the live schema is missing every historical migration. See [the production audit](./database-audit-2027-01-01.md) for the observed state and advisor findings.

## Rules

1. Never delete a historical SQL file because it appears old or redundant.
2. Never replay a historical migration against production without proving its application state and idempotency.
3. Do not infer execution order from filenames, timestamps or Git commit order alone.
4. Record each migration's purpose, dependencies, checksum, application date/environment and verification result.
5. New migrations must use ordered unique versions, descriptive names and reviewable SQL diffs.
6. Prefer forward fixes over editing a migration that may already have run in a shared environment.
7. Test migrations against a disposable/staging database before production.
8. Back up production and document rollback/recovery before material schema or data changes.
9. Review RLS policies, table grants, function execution grants, triggers and RPC permissions as part of every relevant migration.
10. Keep secrets and production data out of migration files and generated artifacts.

## Controlled transition to Supabase CLI migrations

The root-level SQL files are historical source material and must remain in place until reconciliation is complete.

Required sequence:

1. Capture a canonical schema-only dump of the live project, including schemas, tables, constraints, indexes, functions, triggers, policies, grants, extensions and relevant storage metadata.
2. Inventory every root SQL file and identify its dependencies, destructive statements, data changes and intended final definitions.
3. Compare the live catalog against the initial schema and every feature migration. Record each object as present-and-matching, present-but-different, missing, or live-only.
4. Resolve differences with the application owner before producing a baseline.
5. Create a versioned baseline that represents the reconciled live schema. Do not execute it against the existing production database as if it were a new change.
6. Establish migration tracking using the supported Supabase CLI workflow only after validating the baseline procedure on a disposable/staging project.
7. Keep historical SQL files archived or linked as provenance; do not silently rewrite their contents or mark unverified files as applied.
8. Put all new schema changes in `supabase/migrations/` and require CI checks plus staging validation.


### Obtaining the canonical live schema dump

Supabase's supported CLI `db dump` command uses `pg_dump` with Supabase-specific filtering. The default dump is schema-only (no table data and no custom roles) and includes the project's custom schema objects such as public tables, constraints, indexes, functions, triggers and RLS policies.

Do this from a trusted local terminal with the Supabase CLI and Docker available. Retrieve the database connection string from the Supabase Dashboard's **Connect** panel. Do not paste the connection string or database password into chat, GitHub issues, source files or shell commands that will be committed.

macOS/Linux shell:

```sh
read -s -p "Supabase database connection string: " SUPABASE_DB_URL
printf '\\n'
npx supabase db dump --remote="$SUPABASE_DB_URL" -f supabase/audit/live-schema.sql
unset SUPABASE_DB_URL
```

PowerShell:

```powershell
$secure = Read-Host "Supabase database connection string" -AsSecureString
$ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
try {
  $env:SUPABASE_DB_URL = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
  npx supabase db dump --remote="$env:SUPABASE_DB_URL" -f supabase/audit/live-schema.sql
} finally {
  Remove-Item Env:SUPABASE_DB_URL -ErrorAction SilentlyContinue
  [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)
}
```

Review the generated file locally for accidental secrets or environment-specific content before sharing it. The dump is sensitive schema/security information even though it contains no application rows. Share it through the private repository branch or upload it directly for review; do not make it public.

The dump excludes Supabase-managed schemas and custom roles by default. Separately inventory customizations on managed schemas (for example, policies on `storage.objects` and triggers on `auth.users`) and compare project grants/default privileges. Do not assume the public-schema dump alone is a complete disaster-recovery backup.

The CLI dump is a schema snapshot, not a migration history. It does not tell us which historical root-level SQL files were applied or when.

## Production rollout controls

- Production DDL and data migrations require a reviewed migration file and explicit approval.
- Do not combine unrelated schema, RLS, Auth, Edge Function and application changes into one rollout.
- Capture pre-change advisor findings and relevant schema state.
- Apply changes in a maintenance window appropriate to risk.
- Verify constraints, grants, RLS, RPC execution and critical workflows after deployment.
- Keep a documented forward-fix or restore plan. A database rollback is not always safe after data has changed.
