# Quality and release controls

## Automated checks

The repository quality workflow:
- checks local HTML references and JavaScript syntax;
- runs Node.js unit tests for shared utilities and customer, order-tracking, driver, merchant, financial administration and administrator review service contracts;
- builds all root-level HTML pages as separate Vite entry points;
- verifies that expected frontend assets are present in the build output; and
- rejects SQL and documentation files in the frontend build output.

These checks catch missing local assets and syntax errors, exercise the shared helpers and service contracts, and verify the multi-page build. They do not prove that Supabase operations, authentication, payments or delivery workflows work against a real backend.

## Required pre-release checks

Before a production release:

- Verify the production Supabase project and environment configuration.
- Confirm that all required database migrations and RPC definitions are present.
- Review RLS policies, table grants, function execution grants and role separation.
- Verify the deployed Edge Function version and its server-side secrets.
- Run customer, merchant, driver and administrator smoke tests.
- Complete a controlled EFT order from placement through payment verification, merchant acceptance, driver delivery PIN verification and settlement.
- Test cancellation, refund eligibility, fee exclusions and audit history.
- Verify backup and recovery procedures.
- Review privacy, terms, food-safety and electronic-commerce disclosures.

A green CI run is not a production-readiness certificate.

## Load testing and the 100-user target

No production capacity claim should be made until a representative test is run against a staging environment with production-equivalent Supabase configuration and realistic anonymised data.

Define 100 concurrent virtual users as 100 active user sessions, not 100 requests per second. Ramp gradually (for example 10, 25, 50, 75, then 100 users), sustain the target for at least 15 minutes, and include realistic mixes of marketplace browsing, store/menu reads, authentication, order tracking and controlled order writes. Do not run payment or refund tests against real customers or live financial accounts.

Record p50/p95/p99 latency, HTTP and RPC error rates, database CPU and connection utilisation, Supabase resource saturation, browser errors and rate-limit responses. A provisional acceptance target is under 1% application errors and p95 under 2 seconds for ordinary interactive reads, with no sustained database saturation or failed order-state transitions. Agree stricter targets from actual product requirements.

Run a separate burst test after the sustained test. Do not infer capacity from a single homepage request or a static hosting benchmark.

## Release discipline

- Work on a short-lived branch.
- Run automated checks and review the diff.
- Use a pull request for review.
- Merge only after checks pass and the change is approved.
- Verify the deployed site and critical workflows after merge.
- Keep a rollback path to the last known-good commit.
