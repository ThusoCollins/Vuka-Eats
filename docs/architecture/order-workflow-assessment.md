# Dash Express order workflow: initial architecture assessment

**Status:** Repository assessment plus read-only live-function verification  
**Date:** 2027-01-01  
**Scope:** Marketplace checkout, EFT payment verification, merchant order transitions, driver assignment and delivery completion. Live function definitions, ACLs, settings and selected indexes were queried read-only on the active Supabase project on 2027-01-01. No production objects were changed.

## 1. Executive finding

Dash Express already has meaningful database-side workflow controls. It is not accurate to describe the order system as entirely browser-driven: the repository contains PostgreSQL functions that validate checkout, lock rows, enforce state transitions, create payment records and record order events.

However, the browser still orchestrates checkout and directly calls multiple RPCs and table endpoints. The repository also contains several historical files that redefine the same critical function. A read-only query of the active database confirmed the live EFT wrapper currently matches the timeline-correction variant, not the later total-correction variant. There is no reliable production migration ledger to explain how that definition was applied. This means we must not assume that the newest-looking SQL file is deployed.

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



### 4.8 Delivery PIN is stored in plaintext despite a hash column

A read-only inspection of the live `orders` table and function bodies found a material security weakness:

- The order table has both `delivery_pin_hash` and `delivery_pin` columns.
- `place_customer_order` generates a PIN, calculates a bcrypt hash into `delivery_pin_hash`, but also writes the original PIN into `delivery_pin`.
- `driver_verify_delivery_pin` compares the submitted PIN against `orders.delivery_pin` (plaintext) and does not use `delivery_pin_hash`.
- `get_customer_order_status` and `get_my_customer_orders` return the plaintext PIN during eligible delivery states.
- The verifier does enforce assigned-driver ownership, `in_transit` state, a five-attempt limit and atomic completion. Those protections should remain.

This means the existing hash column does not currently protect the PIN at rest or serve as the verification source. A database read/backup exposure could disclose active delivery PINs. This is a high-priority security issue, although the current RPC design limits the intended application-level disclosure.

**Required redesign:** make the hash the sole verification source. Preserve the customer-visible PIN requirement through a separately reviewed secure retrieval design. Options include (a) showing the PIN only once after order placement and changing recovery UX, or (b) storing an authenticated-encryption ciphertext with its key managed outside ordinary application tables, while retaining a one-way hash for driver verification. Do not implement ad-hoc reversible encryption or store the key beside the ciphertext. The customer/guest retrieval path must continue to require the correct owner/tracking capability, and the PIN must never be returned to drivers, logs or broad admin list APIs.

Before changing production, test: new order issuance, customer refresh/retrieval, guest tracking, authenticated order history, assigned driver verification, five failed attempts, already-verified replay, expired/completed orders, key rotation/recovery (if encrypted retrieval is selected), and rollback compatibility. Existing active orders need a migration strategy; simply nulling the plaintext column would break PIN verification until the hash-based verifier is deployed.

### 4.6 Unbounded operational list functions

A read-only inspection of the live definitions found no `LIMIT`, `OFFSET` or cursor/page handling in the following list/workspace functions: `merchant_get_store_orders`, `driver_get_workspace`, `admin_list_order_financial_ledger`, `admin_list_driver_earnings`, `admin_list_merchant_settlements`, `admin_list_pending_eft_payments`, `admin_list_pending_order_refunds`, `admin_list_staff_accounts`, `admin_list_store_service_area_requests`, `admin_list_stores_for_review` and `admin_list_delivery_area_fees`. This is a source-level observation, not a measured latency result.

As transaction history grows, returning full operational histories on each refresh can increase database work, response sizes and browser memory. Some pending lists may remain small by design, but historical ledger, earnings, settlement and order lists need bounded query contracts.

**Required change:** define stable pagination (prefer keyset/cursor pagination for large time-ordered datasets), explicit sort order, maximum page size, filters and response metadata. Preserve summary totals separately from page rows where needed. Add indexes only after query-plan review.

### 4.7 Order child-table indexes need review

The live index catalog query did not list an index beginning with `order_id` on `order_items` or `payments`. Tracking, refund and finance functions join/filter those tables by order. This is a credible index candidate, but before DDL we must confirm the actual foreign keys, inspect query plans and assess write overhead in staging. Existing overlapping customer-history indexes also need usage analysis before any removal.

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


## 8. Read-only verification against the active Supabase database

The following live definitions were retrieved with `pg_get_functiondef`, together with identity arguments, return types, SECURITY DEFINER flags, configured search paths and function ACLs. This is a point-in-time observation; it does not replace a canonical schema dump.

| Live function | Verified live signature / access | Verified behaviour |
|---|---|---|
| `place_customer_order_eft` | 10 parameters; `SECURITY DEFINER`; search path `public, pg_temp`; EXECUTE for `anon` and `authenticated` | Calls base order creation, reads persisted final total, moves order to `pending_payment`, rewrites the initial timeline event and creates the EFT payment/ledger state |
| `place_customer_order` | 10 parameters; `SECURITY DEFINER`; search path `public, extensions, pg_temp`; EXECUTE for `anon` and `authenticated` | Uses active delivery-area configuration and store-specific active service-area records; locks products and store; validates stock, store status and same-store basket; creates order/item snapshots, tracking token and delivery PIN |
| `admin_mark_eft_payment_received` | `(uuid,text)`; `SECURITY DEFINER`; EXECUTE for `authenticated` | Calls `private.is_admin()`; locks payment and order; requires both to be pending; updates payment, order, ledger and event together |
| `cancel_customer_order` | Live signature is `(uuid,text)`, with optional reason; `SECURITY DEFINER`; EXECUTE for `anon` and `authenticated` | Allows cancellation while awaiting EFT; for a paid `placed` order, requires verified payment and at least 15 minutes since order creation, records a reason and creates a refund request; rejects other states |
| `merchant_update_order_status` | `(uuid,text,text)`; `SECURITY DEFINER`; EXECUTE for `authenticated` | Checks merchant ownership and permitted transition under an order row lock |
| `driver_accept_delivery` | `(uuid)`; `SECURITY DEFINER`; EXECUTE for `authenticated` | Checks approved/active/available driver; locks driver and order; uses unique delivery order constraint and conflict handling |
| `driver_update_delivery_status` | `(uuid,text,text)`; `SECURITY DEFINER`; EXECUTE for `authenticated` | Requires the assigned driver; allows pickup and in-transit transitions; explicitly rejects direct transition to delivered |
| `driver_verify_delivery_pin` | `(uuid,text)`; `SECURITY DEFINER`; EXECUTE for `authenticated` | Requires assigned driver and in-transit state; limits attempts to five; records verification and delivery completion atomically |
| `get_customer_order_status` | `(uuid)`; `SECURITY DEFINER`; EXECUTE for `anon` and `authenticated` | Resolves an order using the unguessable tracking token and returns the intended tracking/payment/refund/event data, with delivery PIN shown only during eligible delivery states |
| `get_checkout_fee_quote` | `(text,integer)`; `SECURITY DEFINER`; EXECUTE for `anon` and `authenticated` | Returns the fixed R10 service fee and configured area delivery fee for display; the order creation function remains authoritative |

The live cancellation function confirms the 15-minute and verified-EFT checks are implemented in the database. Do not duplicate or weaken these rules in the browser.

The live `place_customer_order_eft` body currently updates the initial `order_events` row from `placed` to `pending_payment`. This matches the inspected `eft-initial-timeline-correction-migration.sql` version. The `eft-order-total-correction-migration.sql` version instead inserts another transition event. The live function's persisted total is read from `orders.total_cents`, and the R10 fee is included through the live order calculation/trigger path. This confirms the importance of preserving the live definition rather than replaying a guessed sequence.

### Live index observations

A read-only catalog query of indexes on the order-related tables found:

- `orders` has indexes for customer history, store/status, dispatch queue, unique tracking token and order number.
- `order_events` has an `(order_id, created_at)` index.
- `deliveries` has unique `order_id` and a driver/created-time index.
- `order_financial_ledger` and `order_refunds` have status/merchant/order indexes and unique order/payment constraints.
- `order_items` currently has only its primary-key index in the inspected catalog; no `order_id` index was listed.
- `payments` currently has primary-key, provider-reference unique and status/created-time indexes; no `order_id` index was listed.

The missing `order_items.order_id` and `payments.order_id` indexes are workload-based candidates because tracking, refund and financial workflows filter by order. Do not create them solely from this observation: confirm foreign-key definitions, query plans and write overhead in staging first. The orders customer-history indexes also overlap and should be evaluated with usage statistics before considering any removal.

### Remaining unknowns

- The full live schema still needs a canonical schema-only dump and reconciliation.
- Query plans and production query volume have not been measured.
- No idempotency key or equivalent replay record is present in the live checkout function signature/body inspected. The exact idempotency design needs a staging migration and concurrency tests.
- The security-advisor findings still require a broader function-by-function and policy-by-policy review.

## 9. Explicitly not done

- No production SQL, function, grant, RLS policy, Auth setting or Edge Function was changed.
- No order or financial data was modified.
- Live definitions for the listed order/driver/EFT functions were read from the active project; this does not constitute a full schema dump or proof that every repository migration matches production.
- No change was made to the existing R10 service-fee rule, EFT-only payment workflow, refund exclusions, driver earnings or delivery rules.
