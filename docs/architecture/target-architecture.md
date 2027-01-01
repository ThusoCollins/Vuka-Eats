# Dash Express target architecture

**Status:** Proposed architecture baseline  
**Date:** 2027-01-01  
**Decision scope:** Application structure and runtime boundaries. This document does not authorize production database changes or a framework rewrite.

## 1. Executive decision

Adopt a **modular monolith** as the target architecture, retaining PostgreSQL and Supabase as the initial platform.

Do not split the application into independently deployed microservices at this stage. Establish domain ownership, stable contracts, transactional boundaries, asynchronous work patterns and operational visibility inside a cohesive system. Extract a domain into a separate service only when measured scale, deployment independence, reliability or team ownership justifies the additional distributed-systems cost.

The existing multi-page customer, merchant, driver and administrator interfaces remain the presentation layer during migration. Their public URLs and approved visual design are compatibility constraints, not reasons to preserve unsafe implementation details.

## 2. Verified current-state observations

The following observations were confirmed from the repository at the time of this assessment:

- The frontend is a Vite-built, static multi-page application. Root HTML documents remain separate entry points.
- `index.html` loads the marketplace controller `app.js`; the customer, merchant, driver, tracking and administration pages have their own controllers.
- A shared browser Supabase client is created in `supabase-client.js` and exposed as `window.vukaSupabase`.
- Browser code calls Supabase directly. The merchant service performs table reads and writes as well as RPC calls; the marketplace controller also owns substantial UI, basket, location and data-loading behaviour.
- Some domain services already wrap RPC calls, including customer account, order tracking, driver operations and financial administration. This is useful extraction work, but it does not yet constitute a complete application/API boundary.
- Critical business operations already use server-side database functions and an Edge Function. These existing contracts must be inspected and preserved or deliberately superseded with regression coverage.
- Driver, merchant and order-tracking pages use periodic refresh. Some polling pauses while the page is hidden, but the application does not yet have a documented event-delivery strategy with reconnect and fallback semantics.
- The frontend package declares React-related dependencies although the documented and inspected application is currently a multi-page HTML/JavaScript application. Dependency removal requires lockfile and build verification; it is not part of this architecture decision.
- The active Supabase schema has RLS enabled on all 38 public tables according to the read-only audit. The audit also identified security-advisor findings that require function-by-function and policy-by-policy review.
- The active Supabase project has no usable migration history recorded. Historical root-level SQL cannot safely be assumed to represent the live schema or applied order.

These observations are not a claim that every workflow has been audited. A complete endpoint, RPC, table, trigger, policy and page dependency inventory remains a required work item.

## 3. Target logical architecture

The target is organised around business capabilities rather than individual pages or database technologies.

### Presentation layer

- Customer marketplace and account
- Merchant workspace and onboarding
- Driver workspace and onboarding
- Administration and operational review

Responsibilities: render the experience, collect input, maintain transient UI state, call typed application contracts and display results. The browser is not authoritative for permissions, prices, delivery eligibility, order transitions, refunds, payouts or ledger calculations.

### Application layer

Owns use-case orchestration and request-level concerns:

- Authentication context and role/ownership authorization
- Input validation and canonical error mapping
- Idempotency for retried commands
- Rate limiting and abuse controls at appropriate boundaries
- Transaction orchestration through database functions
- Event/outbox creation for work that must happen after a transaction
- Request correlation and structured audit metadata

The initial implementation may use Supabase Edge Functions for workflows requiring orchestration, external secrets or provider calls, and PostgreSQL functions for atomic database transactions. Do not introduce a second application server until a concrete requirement warrants it.

### Domain modules

| Domain | Owns |
|---|---|
| Identity and access | Account lifecycle, role separation, staff authorization and permissions |
| Marketplace | Store discovery, publication state and customer-facing availability |
| Catalogue | Products, categories, prices, stock and product media metadata |
| Ordering | Basket validation, order creation, order state machine and cancellation eligibility |
| Payments | EFT instructions, payment verification, provider integration and refund initiation |
| Dispatch | Driver eligibility, assignment, reassignment and dispatch policy |
| Delivery | Pickup, route/status milestones, delivery PIN verification and completion |
| Pricing | Delivery fees, service fee and deterministic price calculation |
| Finance | Financial ledger, merchant settlement, driver earnings and payout reconciliation |
| Notifications | Notification records, delivery attempts, retries and channel adapters |
| Administration | Approval workflows, staff operations, configuration and audit review |

Each module must expose explicit contracts. A module must not reach into another module's private implementation or duplicate its business rules. Cross-domain operations should call an application use case or a deliberately defined database transaction function.

### Infrastructure adapters

- Supabase Auth for identity/session lifecycle
- PostgreSQL for durable transactional state and constraints
- Supabase Storage for controlled media/document storage
- Supabase Edge Functions for trusted orchestration and external integrations
- A durable queue/outbox mechanism for asynchronous work, selected and load-tested before production use
- Observability for logs, metrics, traces, audit events and alerts

## 4. Runtime and data-access rules

### Browser access

The browser may:
- Authenticate through Supabase Auth.
- Read appropriately scoped user-owned or public data through RLS-protected queries.
- Upload files only through storage policies and validated metadata rules.
- Invoke explicitly approved RPCs and Edge Function contracts.

The browser must not:
- Decide whether a user is an administrator, merchant or eligible driver.
- Authoritatively calculate financial amounts.
- Bypass order-state transition rules.
- Authorize refunds, payouts, delivery assignment or staff actions.
- Hold service-role credentials or provider secrets.

Direct table writes should be retained only where the operation is simple, user-scoped, protected by RLS and does not cross a business invariant. Business commands should be performed through trusted server-side use cases or transactional database functions.

### PostgreSQL transactions

Keep invariants close to the data they protect. Operations that must succeed or fail together belong in one database transaction, exposed through a narrowly scoped function or trusted application operation.

Examples include:
- Creating an order with its items and immutable price snapshot.
- Accepting or transitioning an order while checking its current state and actor.
- Assigning a driver while preventing conflicting active assignments.
- Recording a refund or payout transition with its ledger effects.
- Completing a delivery and creating the corresponding earning/ledger records.

Do not replace working functions until their full behaviour, grants, caller identity, return shape and failure semantics are documented and tested.

### Idempotency and concurrency

Every externally retriable business command must have a documented idempotency strategy. Database uniqueness and transaction locking should protect against duplicate order creation, repeated financial transitions and conflicting driver assignments. Client-side disabled buttons are not concurrency control.

### Events and background work

Use asynchronous processing for work that should not hold up a customer request, such as notifications, provider callbacks, reporting projections and retryable integration calls.

A business transaction must durably record the event/outbox item before returning success. Workers must be safe under at-least-once delivery: retries and duplicate messages must not duplicate side effects. Define retry limits, dead-letter handling, monitoring and replay procedures before enabling a queue in production.

Realtime updates are a delivery mechanism, not the source of truth. Clients must recover by re-reading authorized state after reconnect and retain a controlled fallback refresh strategy.

## 5. Reliability, security and performance requirements

- RLS and server-side authorization are mandatory, with deny-by-default access and explicit guest workflow exceptions.
- Role separation must be enforced server-side for every protected operation.
- Critical writes must be transactional and idempotent.
- List endpoints must support pagination and bounded result sizes.
- Database queries must be reviewed with representative query plans and workload-based indexes.
- No unbounded fan-out, unbounded polling or unbounded background retry loops.
- External integrations must use timeouts, bounded retries, idempotency and explicit failure states.
- Logs must carry request/correlation identifiers and must not contain credentials, payment secrets, delivery PINs or unnecessary personal data.
- Operational metrics must cover request latency/error rates, database saturation, queue age/failures, order-state transition failures, payment reconciliation and delivery assignment outcomes.
- Backups, restore testing, incident procedures and rollback plans are part of production readiness.

## 6. Migration strategy

Migrate incrementally using a strangler approach. Keep the existing application available as the behavioural reference while replacing one use case at a time.

1. **Inventory and baseline:** map all public pages, browser database calls, RPCs, Edge Functions, tables, triggers, policies, storage policies, external dependencies and business workflows. Record each operation's caller, authorization, data touched, transaction boundary, current contract and tests.
2. **Database governance:** obtain a canonical schema-only dump; reconcile it with historical SQL and the live project; establish a baseline migration without replaying historical scripts. Create a disposable/staging database and test restore/migration procedures.
3. **Domain contracts:** define input/output schemas, authorization rules, error codes, idempotency keys and transaction ownership for each critical use case.
4. **First vertical slice:** migrate one complete workflow end-to-end (recommended: order placement and order-state transitions) behind the existing page URL. Include integration tests against staging.
5. **Financial and delivery slices:** migrate payment verification/refund, dispatch/assignment, delivery completion and ledger effects with concurrency and duplicate-request tests.
6. **Remaining modules:** migrate catalogue, merchant operations, customer account, administration and notifications in bounded increments.
7. **Frontend adapter migration:** replace direct calls progressively with typed domain clients; preserve HTML entry points, URLs and approved presentation.
8. **Asynchronous processing:** introduce an outbox and queue only after defining retry, duplicate and recovery semantics.
9. **Operational verification:** run security, end-to-end, failure-injection and representative load tests. Compare old and new results before switching traffic.
10. **Retirement:** remove old paths only after telemetry and regression tests show the replacement is complete.

## 7. First vertical slice and acceptance criteria

The initial repository-level and live-function order workflow assessment is recorded in [order-workflow-assessment.md](order-workflow-assessment.md). It now documents a high-priority plaintext delivery-PIN storage weakness and the required safe remediation design. The read-only live schema ownership map is recorded in [live-schema-domain-inventory.md](live-schema-domain-inventory.md). It identifies the existing server-side controls, the browser checkout orchestration, the missing checkout idempotency contract and conflicting historical EFT function definitions. It is a source assessment, not confirmation of the deployed function bodies.

The first implementation slice should be **order placement and order lifecycle**, because it crosses marketplace availability, pricing, customer identity/guest access, payments, merchant operations and later dispatch.

Before implementation, document the existing order schema and RPC contracts. Then define:
- An authoritative order state machine and permitted actor for each transition.
- A server-side order-creation operation that validates store publication/open state, product availability, delivery eligibility, quantities and price snapshot.
- Atomic creation of the order and its line items.
- A request idempotency key and database uniqueness guarantee.
- A durable audit trail for state transitions.
- Explicit payment-pending/verified semantics consistent with the existing EFT workflow.
- A stable response contract for the existing customer checkout UI.
- Integration tests for success, stale price, unavailable product/store, out-of-area order, duplicate submission, unauthorized transition and concurrent conflicting transitions.

The slice is acceptable only when it passes unit and staging integration tests, preserves the existing business rules, has no unreviewed production schema change, and can be rolled back without losing orders.

## 8. Explicit non-goals and constraints

- No microservice split at this stage.
- No wholesale rewrite of the frontend framework.
- No visual redesign.
- No public URL changes.
- No abandonment of the active Supabase project without measured justification.
- No production DDL, policy/grant changes, Auth changes or Edge Function deployment as part of documentation work.
- No claim of a specific concurrency capacity until representative load tests pass.

## 9. Decision gates

A change is not ready for production merely because it builds. Each vertical slice must demonstrate:
1. Contract and domain ownership are documented.
2. Authorization is enforced outside the browser.
3. Transactions and idempotency cover the business invariant.
4. Unit, integration and relevant end-to-end tests pass.
5. Logs and operational failure handling exist.
6. Staging performance is measured under representative concurrency.
7. Rollback and data compatibility are understood.
