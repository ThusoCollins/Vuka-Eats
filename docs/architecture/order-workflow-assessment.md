# Dash Express order workflow: initial architecture assessment

**Status:** Repository/source assessment only  
**Date:** 2027-01-01  
**Scope:** Marketplace checkout, EFT payment verification, merchant order transitions, driver assignment and delivery completion. This is not a certification of the live database implementation.

## 1. Executive finding

Dash Express already has meaningful database-side workflow controls. It is not accurate to describe the order system as entirely browser-driven: the repository contains PostgreSQL functions that validate checkout, lock rows, enforce state transitions, create payment records and record order events.

However, the browser still orchestrates checkout and directly calls multiple RPCs and table endpoints. The repository also contains several historical files that redefine the same critical function. There is no reliable production migration ledger to establish which definition is live. This means we must not assume that the newest-looking SQL file is deployed.

The first vertical slice should therefore consolidate and verify the **order command contract** while preserving the existing database invariants—not replace the order workflow wholesale.

## 2. Observed request path

The current marketplace checkout in `app.js` performs several client-side steps:

1. Reads public stores and products through the browser Supabase client.
2. Calls `get_store_service_area_availability` for marketplace area display.
3. Calls `store_can_deliver_to_area` for the selected checkout store and area.
4. Calls `get_checkout_fee_quote` to display a fee estimate.
5. Calls `get_public_eft_bank_details` to display EFT instructions.
6. For an authenticated customer, reads/saves the customer profile using customer RPCs.
7. Calls `place_customer_order_eft` with recipient, address, coordinates, item JSON and note.
8. Stores the returned tracking token in browser session storage and displays the EFT reference.

The fee quote is a display estimate. The database order-creation function must remain authoritative for product prices, availability, delivery eligibility and final totals.

## 3. Existing server-side protections found in repository SQL

The following behaviours were found in the inspected SQL source files:

| Operation | Existing protection in source | Architectural implication |
|---|---|---|
| Base order creation | Validates recipient/address and item count/quantity; locks selected product rows and the store; verifies availability, stock, one-store basket and delivery area; writes order and line-item snapshots | Preserve transaction-level validation and price snapshots |
| EFT order wrapper | Calls base order creation, moves the order to `pending_payment`, creates a manual EFT payment and updates the financial ledger | Keep unpaid orders out of merchant fulfilment |
| EFT verification | Checks administrator identity; locks payment and order rows; requires pending payment and pending-payment order state; updates payment, order and ledger; records an event | Preserve atomic verification and state preconditions |
| Merchant transition | Locks the owned order and validates allowed transitions; cancellation restores stock and creates a refund request | Keep ownership and transition checks server-side |
| Driver acceptance | Locks the approved, active, available driver and order; uses a uniqueness conflict path to prevent two drivers accepting the same order | Preserve contention protection |
| Driver delivery | Validates assigned driver and permitted state progression; delivery PIN verification is a separate RPC path | Preserve proof-of-delivery as a required completion gate |
| Customer cancellation | Locks the order, checks eligible states, restores stock and updates pending EFT/ledger state; invokes refund-request logic | Preserve refund calculation and audit trail |

The order lifecycle already records `order_events` in the inspected functions. The target design should formalise this as the canonical audit history rather than introduce a competing event log.

## 4. Specific architectural gaps and risks

### 4.1 No request idempotency contract at checkout

The inspected `place_customer_order_eft` signature accepts customer details, address, coordinates, items and note, but no client-generated idempotency key. The inspected base `place_customer_order` source creates a new order and tracking token for each successful invocation. The checkout button is disabled during a request, but that is not protection against retries, refreshes, duplicated network submissions or a client retry after a timeout.

**Required change:** add a server-enforced idempotency contract to the order-creation use case. The key must be scoped to the authenticated customer or guest checkout session, persisted with a unique constraint, and return the original order result for a replay. The exact schema and migration must wait for live-schema reconciliation and staging tests.

### 4.2 Checkout orchestration is in the browser

The browser performs the fee quote, availability checks, profile save and order submission as separate calls. The final order RPC revalidates critical values, which is good, but the orchestration and recovery contract are distributed across the page controller.

**Required change:** define one versioned order-placement application contract. The server-side operation must revalidate store/product state, area eligibility, all prices and fees, customer/guest rules, and EFT configuration within the authoritative transaction. UI-only quote calls may remain for display.

### 4.3 Historical function definitions conflict

The repository contains multiple root-level SQL files that each use `CREATE OR REPLACE FUNCTION public.place_customer_order_eft(...)`:

- `manual-eft-payments-migration.sql`
- `eft-initial-timeline-correction-migration.sql`
- `eft-order-total-correction-migration.sql`

The inspected definitions are not identical. For example, the timeline-correction file updates the initial `order_events` row from `placed` to `pending_payment`, while the later total-correction definition inserts a separate `placed -> pending_payment` event. The manual EFT file also contains a wrapper revision with a different response-total handling path.

This is direct evidence that filenames and apparent chronology cannot be treated as a reliable migration ledger. Replaying these files in an assumed order could silently replace important behaviour.

**Required change:** obtain a canonical live schema dump, inspect the live function definition and grants, reconcile all historical versions and only then establish a baseline migration.

### 4.4 Idempotency and replay semantics differ by command

Some existing commands already have useful state-based replay protection: EFT verification requires the payment and order to remain pending, while merchant and driver transitions validate the current state under row locks. Checkout creation does not expose an equivalent request idempotency contract in the inspected signature.

**Required change:** document retry semantics separately for each command. A repeated transition may return a clear already-applied result where safe; it must never repeat a financial side effect.

### 4.5 Guest and account checkout must remain explicit

The existing order creation supports both authenticated and guest callers, and the public checkout RPC is granted to `anon` and `authenticated` in the inspected migration. This is an intentional capability with a sensitive tracking-token boundary.

**Required change:** retain guest checkout as an explicit use case. Test token entropy/handling, rate limits, ownership, replay behaviour and data minimisation. Do not blanket-revoke anonymous execution or expose order records through direct table reads.

## 5. Proposed target command contract

The exact implementation contract should be finalised only after the live function and schema have been reconciled. The logical request should contain:

- `idempotency_key`: client-generated opaque key for one checkout attempt.
- `customer_mode`: authenticated customer or guest.
- `recipient`: validated name and phone; email where applicable.
- `delivery`: address, area, optional coordinates and instructions.
- `items`: product identifiers and quantities only; never trust browser-supplied prices or totals.
- `customer_note`: optional bounded text.

The server response should contain:
- Stable order identifier and order number.
- Tracking capability returned only to the legitimate caller.
- Authoritative line/fee/total breakdown in integer cents.
- EFT payment reference and payment-pending status.
- Whether the response is the original result of an idempotent replay.

Do not put the raw tracking token or other secrets in application logs.

## 6. First implementation sequence

1. Capture live definitions, signatures, grants and dependencies for the order RPCs and relevant triggers.
2. Reconcile them against all root-level SQL definitions and the live schema dump.
3. Write integration tests for current behaviour before changing any function.
4. Define the idempotency record and transaction semantics in a staging migration.
5. Implement the order application contract while keeping the existing public checkout page and response compatibility adapter.
6. Test duplicate submissions, timeout/retry, concurrent product stock contention, store closure during checkout, stale price, area eligibility changes, guest/account role boundaries and EFT configuration changes.
7. Only after parity is demonstrated, route the existing checkout UI through the new contract.
8. Retire the old call path after staging verification and monitored rollout.

## 7. Explicitly not done

- No production SQL, function, grant, RLS policy, Auth setting or Edge Function was changed.
- No order or financial data was modified.
- No claim is made that the inspected repository SQL exactly matches the deployed function definitions.
- No change was made to the existing R10 service-fee rule, EFT-only payment workflow, refund exclusions, driver earnings or delivery rules.
