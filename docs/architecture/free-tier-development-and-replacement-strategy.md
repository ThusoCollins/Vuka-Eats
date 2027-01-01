# Free-tier development and controlled replacement strategy

**Status:** Engineering decision for Dash Express  
**Date:** 2027-01-01  
**Database:** Existing Supabase project remains the production database until an explicitly tested cutover.

## Non-negotiable cost constraint

Dash Express is being developed on the Supabase Free plan. Until the marketplace generates revenue and the owner explicitly approves a change:

- Do not create Supabase paid branches or paid projects.
- Do not upgrade the Supabase organisation or project.
- Do not approve any recurring compute, storage, egress, routing, email, monitoring, or other third-party charge.
- Do not introduce a dependency whose normal operation requires a paid tier.
- Prefer local development, deterministic fixtures, mocked external providers, and free-tier-compatible services.
- Check current provider limits and terms before relying on a free tier; free tiers can change and may impose quotas, inactivity pauses, or operational restrictions.

A free plan is a budget constraint, not permission to weaken security, data integrity, backups, or payment correctness.

## Environments without paid Supabase staging

Use three logical environments, with only the existing Supabase project hosted:

1. **Local development and integration:** Run the Supabase local stack with the Supabase CLI and Docker where available. Apply the reviewed baseline and forward migrations locally. Use synthetic fixtures only. Never copy production customer, address, order, payment, identity, or driver-document data into local development.
2. **Production:** The existing Supabase project remains the only hosted database and continues serving the live application while replacement work is developed. Do not use it for experimental DDL or test orders.
3. **Pre-release verification:** Use local integration tests, repository CI, static SQL checks, function tests, and a documented manual regression checklist. If a production-safe test cannot be performed locally, mark it as a release gate rather than silently testing against live customer data.

A Supabase hosted development branch is explicitly out of scope while it incurs charges. A blank branch is not a substitute for staging: it does not contain production data and cannot recreate a live schema when the production migration ledger is empty.

## Database baseline and migration discipline

The live project currently has no usable Supabase migration history. The existing historical SQL files are not a reliable ordered migration chain and must not be replayed alphabetically.

Before changing production schema:

1. Produce and review a complete schema-only baseline from the live database, including tables, constraints, indexes, functions, triggers, RLS policies, grants/default privileges, extensions, storage policies, and relevant database settings.
2. Reconcile that baseline against the catalog inventory, generated TypeScript types, application queries, and historical SQL. Record unresolved drift.
3. Establish a local baseline that represents the current live schema without replaying historical SQL as if it were a migration.
4. Add every subsequent schema change as a numbered, reviewed, forward-only migration. Test it against the local baseline and synthetic fixtures.
5. Take and verify an appropriate recoverable backup before any production migration. Define rollback or forward-fix steps for each migration.
6. Apply production changes only when the migration is additive/backwards-compatible, the recovery path is understood, and the release gate is met.

Do not run destructive cleanup, broad privilege revocations, or security-policy rewrites directly against production merely to make the schema look cleaner.

## Replacing the current application

The target is one Dash Express application with the modernised modular architecture. The legacy implementation is a compatibility reference during the transition, not a permanent second product.

Replacement sequence:

1. **Inventory and parity:** Map every live customer, merchant, driver, and admin workflow, including edge cases, database RPCs, triggers, storage access, financial ledger behaviour, and notification paths.
2. **Build the replacement in parallel in source control:** Implement modules and tests without disrupting the running application or changing its UI unless separately requested.
3. **Preserve contracts first:** Keep existing URLs and externally used database contracts working while the new implementation is introduced. Where contracts must change, add a compatibility layer or a coordinated migration.
4. **Migrate data in place where possible:** Prefer additive schema changes on the existing database over copying production data to a new project. Preserve user identities, stores, products, orders, payment records, refunds, payouts, delivery records, and audit history.
5. **Verify end-to-end parity:** Test registration and role separation; merchant store/menu/area management; customer browsing and checkout; EFT verification; order acceptance/cancellation/refunds; driver assignment, delivery PIN and completion; admin operations; financial calculations; and storage permissions.
6. **Cut over deliberately:** Release the new application only after automated checks and real browser/device regression tests pass. Keep a tested rollback path to the previous application version.
7. **Retire legacy code gradually:** Remove old controllers, RPCs, triggers, and schema only after telemetry and regression evidence show that no supported workflow depends on them. Do not delete historical financial or audit records.

The cutover is not a database reset. Existing production records remain authoritative and must remain accessible through the replacement.

## Delivery pricing and external services

Road-distance pricing must be calculated server-side using a routing provider and persisted quote lifecycle. The provider adapter must fail closed on errors; no straight-line or area-fee fallback may silently determine a new quote.

During free-tier development:
- Use deterministic mocked routing responses for automated tests.
- Do not assume a public demo routing endpoint is suitable for production traffic or has a service-level guarantee.
- Do not activate a paid routing API or other paid service without a separate explicit approval.
- Keep serviceability checks separate from price calculation and preserve the existing service-area rules until the replacement path has passed end-to-end tests.

## Explicit release gates

Do not merge or deploy a production cutover solely because the code compiles. Required evidence includes:

- CI tests and production build pass on the exact release commit.
- Local Supabase baseline and migrations apply cleanly.
- RLS, grants, default privileges, SECURITY DEFINER functions, and storage policies have been reviewed for intended callers.
- EFT order placement, payment verification, cancellation/refund rules, R10 service fee treatment, delivery fee calculation, and financial ledger totals reconcile.
- Delivery PIN compatibility and access control are tested end-to-end.
- Existing user/store/order data is preserved.
- Browser/device regression covers customer, merchant, driver, and admin workflows.
- Backup and rollback/forward-fix procedures are documented and tested.
- No paid infrastructure has been provisioned without explicit approval.

## Owner actions

The owner should only be asked to perform tasks that require their direct access or real-world judgement, such as confirming a business rule, testing a real device/account workflow, authorising a production change, or approving a future paid service. Repository analysis, implementation, local tests, documentation, and CI maintenance remain engineering tasks.
