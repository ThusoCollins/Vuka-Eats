# Supabase production audit — 2027-01-01

## Scope and safety

Read-only inspection of the active Supabase project referenced by `supabase-client.js` in this repository.

- Project reference: `agcsxakvhsxwftrmemyz` (Vuka Eats).
- Database: PostgreSQL 17.12.
- Region: EU West (Ireland).
- The separate Dash Express project reference was inactive during this audit and was not queried.
- No SQL, migrations, grants, policies, Edge Functions, Auth settings, or production data were changed.

This report records advisor findings and catalog observations. Advisor warnings are not automatically confirmed vulnerabilities; every remediation must be tested against the application's intended role and RPC contracts.

## Verified database inventory

- 38 tables in the `public` schema; all 38 have RLS enabled.
- Generated TypeScript definitions include the public-schema tables, RPC signatures and enum types.
- 14 non-internal application triggers were found.
- Role-exclusivity triggers exist for users, merchant applications, driver applications and customer profiles.
- Store-limit enforcement trigger exists on `stores`.
- Delivery-radius enforcement triggers exist on `orders` and `store_service_areas`.
- Order financial-ledger creation, allocation snapshot and status-update triggers exist.
- The deployed Edge Function inventory includes `manage-staff-auth` and `clever-api`.

The generated TypeScript snapshot at `src/integrations/supabase/database.types.ts` is derived from the live public schema. Regenerate it after approved schema changes.

## Supabase advisor findings

### Security

| Advisor finding | Count | Initial disposition |
|---|---:|---|
| Public/anon can execute SECURITY DEFINER functions | 17 | Review each function and its caller contract; do not blanket revoke |
| Authenticated users can execute SECURITY DEFINER functions | 73 | Review each function's internal authorization and grants |
| Leaked password protection disabled | 1 | Enable after checking Auth configuration and rollout impact |
| Mutable function search path | 1 | Set a fixed safe search_path on `delivery_area_distance_km` |
| RLS enabled with no policies | 18 | Likely RPC-only tables; verify grants and all access paths |

The public/anon function findings include intended guest workflows such as order placement, order tracking and public fee/availability lookups, as well as trigger functions. Trigger-returning functions cannot be invoked as ordinary RPC functions, so the advisor warning must be interpreted in context. Do not revoke execution from guest-facing RPCs without updating and testing their call paths.

The reviewed administrator-prefixed RPC definitions include `private.is_admin()` authorization checks. This was a targeted review, not a proof that every privileged function is correct.

### Performance

| Advisor finding | Count | Initial disposition |
|---|---:|---|
| Auth RLS initialization-plan warnings | 5 | Review policy expressions; use scalar subqueries where appropriate |
| Multiple permissive policies | 41 | Inspect table/role/command combinations and consolidate only when semantics are preserved |
| Unindexed foreign keys | 44 | Prioritise high-volume order and marketplace relationships using query plans |
| Unused indexes | 11 | Observe over representative traffic before considering removal |

Permissive policies combine with OR semantics. Consolidation must preserve the exact intended owner, merchant, driver, customer and administrator access rules.

### RLS and grants

All 38 public tables have RLS enabled. Eighteen tables have no direct RLS policies. With RLS enabled and no applicable policy, direct table access is denied; RPCs and privileged server-side operations still require independent review.

Catalog inspection found unnecessary table privileges including `TRUNCATE`, `TRIGGER` and `REFERENCES` granted to API roles on `merchant_applications` and `platform_financial_settings`. Remove only after validating actual application requirements and testing a least-privilege grant set in staging.

Neither `anon` nor `authenticated` has CREATE privilege on the public schema.

### Storage

- `driver-documents` is private, with a 10 MB limit and PDF/JPEG/PNG MIME restrictions. Policies constrain applicant access and administrator review.
- `merchant-product-images` is public-read, with a 5 MB limit and JPEG/PNG/WebP restrictions. Writes are constrained by store ownership.
- These settings align with the intended use cases; no storage changes were made.

### Edge Functions

- `manage-staff-auth` has gateway JWT verification disabled. Its function body performs manual Supabase user validation and checks active administrator status. Preserve this application-level check. Assess whether gateway JWT verification can be enabled without breaking the existing invocation contract.
- `clever-api` is deployed but no repository reference was identified in the targeted search. Confirm no external consumer before removal.
- No Edge Function was deployed or modified.

## Migration governance gap

The live Supabase migration listing returned no recorded migrations, and the database did not expose a `supabase_migrations` schema. The repository stores its historical SQL files at the root and has no `supabase/migrations` directory.

This does not prove that the live schema is missing the SQL changes. It means the repository and Supabase do not currently provide a trustworthy ordered migration ledger for this project.

**Do not replay the root SQL files and do not create a baseline by guessing.** First compare the live schema, functions, policies, triggers, grants, extensions, storage configuration and Edge Function source with the repository's intended final state. Then establish a baseline that accurately represents the live state and record the baseline in a controlled, reviewed migration workflow.

## Remediation sequence

1. Preserve this read-only inventory and generated schema types.
2. Obtain a canonical schema dump and reconcile it against every root SQL file and the live catalog.
3. Establish migration tracking only after reconciliation; do not replay historical migrations.
4. Review every SECURITY DEFINER function's owner, grants, fixed search_path, caller identity checks and data exposure.
5. Remove unnecessary API-role table privileges using a tested, minimal grant set.
6. Enable leaked-password protection after reviewing Auth settings and user impact.
7. Fix the mutable search_path on `delivery_area_distance_km`.
8. Review and consolidate RLS policies with regression tests for each role.
9. Add selected foreign-key indexes after inspecting production query plans and write overhead.
10. Run integration tests and a staged load test; do not claim 100-user capacity until measured.

## Change boundary

This audit does not authorise production DDL, grants, policy changes, Auth configuration changes, Edge Function deployment, data edits or migration replay. Those changes require reviewed SQL, staging validation, a backup/rollback plan and a separately approved production rollout.
