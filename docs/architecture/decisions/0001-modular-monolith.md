# ADR 0001: Modular monolith for Dash Express

- **Status:** Accepted as the proposed target; implementation subject to staged review
- **Date:** 2027-01-01

## Context

Dash Express is a Supabase-backed, static multi-page application with customer, merchant, driver and administration workflows. Existing browser controllers call Supabase directly, while selected critical workflows already use PostgreSQL functions and an Edge Function. The live database has no reliable migration ledger, so production schema changes cannot safely be inferred from repository SQL files.

The application needs stronger domain boundaries, trusted command handling, transaction safety, idempotency, asynchronous processing and operational observability without losing established business behaviour.

## Decision

Adopt a modular monolith on the existing Supabase/PostgreSQL platform as the target architecture.

- Organise code around business domains and explicit contracts.
- Use PostgreSQL functions/transactions for atomic data invariants.
- Use Supabase Edge Functions for trusted orchestration, external integrations and secret-bearing operations where appropriate.
- Retain narrowly scoped RLS-protected direct reads and simple user-owned operations where justified.
- Use durable outbox/queue processing for asynchronous work once delivery and recovery semantics are specified.
- Keep existing multi-page interfaces and public URLs during the migration.
- Defer microservices until measured operational or organisational needs justify extraction.

## Consequences

### Positive

- Clearer ownership of business rules and data operations.
- Fewer cross-portal dependencies and duplicated rules.
- Atomic financial, order and delivery operations.
- Lower operational complexity than premature microservices.
- Ability to extract a domain later behind stable contracts.

### Costs and trade-offs

- Requires disciplined domain boundaries inside a shared deployment.
- PostgreSQL functions and Edge Functions need explicit versioning and integration tests.
- A modular monolith still requires capacity planning and load testing.
- Incremental migration temporarily requires old and new paths to coexist.

## Rejected alternatives

### Immediate microservices

Rejected because independent deployment, service discovery, distributed transactions, queue operations and cross-service observability would add complexity before scale and team requirements are measured.

### Full frontend framework rewrite

Rejected because framework choice does not solve authorization, transactional integrity, database contention or backend scalability. It would add migration risk without addressing the primary constraints.

### Continue with browser-first data access

Rejected as the long-term pattern because it makes it too easy for workflow orchestration and business decisions to remain distributed across page controllers. Some RLS-protected reads and simple operations may remain direct by design.

## Safety constraints

No production database, Auth, RLS, grant, storage or Edge Function changes are authorized by this ADR. Every workflow migration requires a reconciled schema, staging tests, regression coverage and a rollback plan.
