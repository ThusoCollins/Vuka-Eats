# Live Supabase order-flow audit

**Project inspected:** Vuka Eats Supabase project `agcsxakvhsxwftrmemyz`  
**Inspection type:** Read-only catalog and function-definition review  
**Database:** PostgreSQL 17.12  
**Status:** Findings only. No production DDL, data writes, grants, policy changes, or function replacements were performed.

## Scope and catalog baseline

The live project currently reports:

- 38 public tables.
- RLS enabled on all 38 public tables (from the table inventory).
- 67 public RLS policies.
- 14 non-internal public-table triggers.
- 76 public-schema functions.
- Installed extensions: `pgcrypto` 1.3 and `uuid-ossp` 1.1 in the `extensions` schema, `pg_stat_statements` 1.11 in `extensions`, `supabase_vault` 0.3.2 in `vault`, and `plpgsql` 1.0 in `pg_catalog`.
- The Supabase migration ledger was previously inspected and found empty. This is not evidence that the live database is empty; it means migration history is not represented by an established Supabase migration chain.

A generated schema baseline must not be inferred from a list of table definitions or from historical root-level SQL files. Before creating a baseline migration, obtain and verify a complete schema-only dump or an equivalent exhaustive catalog representation, including object ownership, sequences, enums, constraints, indexes, triggers, functions, grants, RLS policies, storage policies, and extension configuration.

## Existing checkout and order placement

### Current quote RPC

`public.get_checkout_fee_quote(text, integer)`:

- Resolves the customer-entered area through `delivery_area_fees`.
- Uses the area's configured `fee_cents` as the delivery fee.
- Hardcodes the service fee to 1,000 cents (R10).
- Returns the subtotal, fees, and total.
- Does not calculate road distance or accept a route quote identifier.

This RPC is not suitable as the authoritative quote endpoint for the new distance-based model.

### Current order RPC

`public.place_customer_order(...)` currently:

1. Validates recipient details, address text, area text, and basket size.
2. Resolves an active `delivery_area_fees` row.
3. For authenticated users, upserts the `public.users` customer profile.
4. Locks each product row, validates availability and stock, enforces a single-store basket, and snapshots product name and price into order items.
5. Requires an active `store_service_areas` relationship for the selected area.
6. Uses the area's configured fee as the delivery fee.
7. Inserts a customer address and links the order to it.
8. Inserts the order, item snapshots, stock decrements, and initial order event.
9. Generates a delivery PIN, stores a bcrypt hash and also stores the plaintext PIN in `orders.delivery_pin`.
10. Returns the guest tracking token and delivery PIN.

The current RPC does not accept a server-issued quote ID and independently calculates the delivery fee from area configuration. The order trigger `enforce_order_delivery_radius` also resolves the delivery area, checks area exclusions and approved area eligibility, and applies a straight-line store-to-customer radius check when coordinates exist. This is a separate serviceability gate from routed road-distance pricing and must be deliberately redesigned rather than accidentally bypassed.

### EFT wrapper

`public.place_customer_order_eft(...)` calls `public.place_customer_order(...)`, then changes the new order to `pending_payment`, updates the initial order event, inserts a `manual_eft` payment row, and updates the order financial ledger with the EFT reference and pending state.

The replacement order-placement path must preserve the EFT reference, payment row, payment status, initial timeline event, and ledger state in the same database transaction as quote consumption and order creation. A failure at any step must roll back the entire operation.

## Financial allocation and ledger triggers

The order-insert financial snapshot trigger is implemented by `private.snapshot_order_financial_allocations()`. It currently:

- Reads the configured driver earning from `platform_financial_settings`.
- Forces `service_fee_rate_basis_points = 0`.
- Forces `service_fee_cents = 1000` (R10).
- Sets the driver earning snapshot.
- Recalculates `total_cents` as subtotal + service fee + delivery fee.

The order-insert ledger trigger `private.create_order_financial_ledger()` snapshots the merchant, food subtotal, service fee, delivery fee, driver earning, and delivery margin.

The order-status ledger trigger updates fulfilment and driver payout states and creates driver earning rows on delivery completion. Any new order function must account for these triggers rather than duplicating their effects.

The server quote service currently requires an explicit pricing policy and does not invent base/per-kilometre rates. Before wiring it to production, the commercial fee policy must be deliberately configured and reconciled with the existing R10 service fee and driver-earning snapshot rules. The database trigger must not silently overwrite a quoted amount with a different policy.

## Pickup and destination trust boundaries

The live `stores` table has latitude and longitude but does not have a pickup-location verification timestamp. The current server-side quote orchestration deliberately requires verified pickup metadata; therefore it cannot treat existing coordinates as verified without a documented review process.

The live `customer_addresses` table has optional latitude and longitude. Existing coordinate rows have previously been classified as test data and must not be promoted to verified customer destinations. User-approved shop and area coordinates may be used in isolated development fixtures only.

A production design needs explicit evidence that the store pickup pin has been checked, plus a customer destination confirmation record bound to the quote. Serviceability (approved zone, exclusions, operating radius) must remain distinct from price calculation (routed road distance).

## Delivery PIN security finding

`public.driver_verify_delivery_pin(uuid, text)` currently compares the submitted PIN against `orders.delivery_pin` in plaintext, even though `delivery_pin_hash` is also populated. It locks the order row, requires the assigned approved driver and `in_transit` state, and caps failed attempts at five.

`public.get_customer_order_status(uuid)` returns the plaintext PIN while the order is in `assigned`, `picked_up`, or `in_transit`.

Do not simply null the plaintext field: the current driver verification function depends on it, and active deliveries could become unverifiable. A safe migration needs a transition design that supports existing active orders while moving new orders to a secure customer-retrievable representation (for example, authenticated encryption with a key held outside the database) and retaining a one-way verifier for driver PIN checks. Update both the driver verifier and customer tracking RPC together, with explicit compatibility and retirement conditions for legacy rows.

## RLS and function-security observations

- RLS is enabled on all 38 public tables, but this does not by itself prove the policies are correct.
- The order and payment tables use participant/admin policies and several `SECURITY DEFINER` RPCs. Every replacement privileged function needs explicit actor checks, a fixed safe `search_path`, and least-privilege execute grants.
- The product and store tables contain overlapping legacy and newer policy names with potentially broader predicates. In particular, multiple permissive SELECT policies are OR-combined by PostgreSQL. Policy cleanup should be a separately reviewed change after a full access matrix is documented; it must not be bundled casually into the checkout migration.
- The public checkout functions are security-definer entry points. The new quote/order entry points must validate the authenticated customer or guest context inside the trusted server boundary and must not trust browser-supplied prices, fees, merchant IDs, or order totals.

## Required implementation sequence

1. **Finish the schema baseline.** Obtain a complete schema-only dump or equivalent verified export; reconcile all objects against the live catalogs and historical SQL without replaying old scripts.
2. **Prepare a real staging database.** Do not use a blank Supabase branch as a substitute for production schema. Restore a sanitized schema and only the minimum non-sensitive fixtures required for tests.
3. **Decide and document pricing configuration.** Configure explicit base fee, per-kilometre rate, billing increment, min/max bounds, pricing version, service fee, and driver earning. Confirm how the existing fixed R10 service fee is retained or intentionally changed.
4. **Add trusted pickup and quote persistence.** Store pickup verification evidence and private, expiring, actor-bound quote records. Bind each quote to store, customer/guest identity, destination, basket, price snapshot, route provider/distance, and policy version.
5. **Implement one atomic quote-consuming order transaction.** Lock and consume a valid unexpired quote once; re-read and validate product/store/stock/availability and serviceability; insert immutable destination and item snapshots; create order, event, payment, and ledger state; and roll back all changes on any failure.
6. **Preserve EFT semantics.** Create the pending EFT payment and payment reference as part of the same transaction, not as a later client-side sequence.
7. **Integrate the server quote and order endpoints with checkout.** Remove the client as an authority for delivery price and order total. Keep area eligibility separate from routed-distance fee calculation.
8. **Resolve delivery PIN compatibility and policy overlaps.** Treat these as security workstreams with their own tests and rollout plans.
9. **Verify before release.** Run unit, integration, concurrency, RLS/role, rollback, replay/idempotency, and end-to-end checkout tests in staging; run Supabase advisors; review the migration; then request explicit approval before production migration or deployment.

## Current blockers

- No verified complete schema-only export has yet been obtained.
- No established migration chain exists in the Supabase migration ledger.
- No staging database with a faithful schema has been created.
- No pickup verification evidence exists in the current store schema.
- No production pricing policy values have been approved/configured for the new road-distance model.
- The live checkout and EFT RPCs still use the legacy area-based calculation.
- The delivery PIN plaintext dependency requires a compatibility migration.

**No production database change is authorised by this audit document.**


## Current Supabase advisor snapshot

A fresh read-only `get_issues` check on 2027-01-01 reported these findings:

| Check | Affected count | Interpretation |
|---|---:|---|
| Public role can execute SECURITY DEFINER functions | 17 | Review each exposed function's intended public access and actor validation; do not revoke indiscriminately because guest checkout/tracking may intentionally be public. |
| Authenticated role can execute SECURITY DEFINER functions | 73 | Review each function's authorization boundary and execute grants. |
| Leaked-password protection disabled | 1 | Auth configuration hardening item; no setting was changed. |
| Auth RLS init-plan findings | 5 | Replace row-by-row auth calls with scalar subqueries where semantically correct. |
| Mutable function search path | 1 | Inspect the exact function and pin a safe search path. |
| Multiple permissive policies | 41 | PostgreSQL OR-combines permissive policies; reconcile intended access before removing duplicates. |
| RLS enabled with no policy | 18 | These tables are fail-closed for ordinary roles; confirm whether access is intentionally mediated by privileged RPCs or service-role code. |
| Unindexed foreign keys | 44 | Review workload and existing indexes before adding indexes; do not blindly index every reported key. |
| Unused indexes | 11 | Treat as candidates only; counters may be reset and indexes may serve infrequent critical workloads. |

All three advisor categories (security, performance, and health) returned complete check status. The findings are advisory signals, not proof that each listed object is exploitable or that every recommended change is safe without application-level review.

Relevant Supabase guidance:
- [Database linter: SECURITY DEFINER functions callable by anon](https://supabase.com/docs/guides/database/database-linter?lint=0028_anon_security_definer_function_executable)
- [Database linter: SECURITY DEFINER functions callable by authenticated](https://supabase.com/docs/guides/database/database-linter?lint=0029_authenticated_security_definer_function_executable)
- [Database linter: multiple permissive policies](https://supabase.com/docs/guides/database/database-linter?lint=0006_multiple_permissive_policies)
- [Database linter: unindexed foreign keys](https://supabase.com/docs/guides/database/database-linter?lint=0001_unindexed_foreign_keys)
- [Auth password security and leaked-password protection](https://supabase.com/docs/guides/auth/password-security#password-strength-and-leaked-password-protection)


## Additional catalog reconciliation: constraints, indexes and function ACLs

A further read-only query inspected constraints and function metadata for the order, payment, product, store, delivery, refund and ledger tables.

### Integrity constraints confirmed

- Orders have non-negative checks for subtotal, delivery fee, service fee, discount and total; a non-negative delivery PIN attempt counter; payment-method restriction to `legacy` or `eft_manual`; and foreign keys to customer, store and address.
- Order items enforce positive quantity and non-negative unit price and line total; they reference the order and product.
- Payments enforce non-negative amount, reference the order and optional verifier, and have a unique provider reference.
- Order financial ledger enforces non-negative food subtotal, service fee, delivery fee and driver earning; constrained payment, fulfilment and driver payout states; one ledger row per order.
- Refunds enforce positive amount, one refund per order/payment, a constrained status set and a lifecycle check that requires approval and bank-transfer evidence before a row can be marked refunded.
- Deliveries have a unique order relationship, preventing multiple delivery rows for one order.
- Stores enforce a delivery-radius range of 1–100 km and non-negative legacy delivery fee; product price and stock checks remain in place.

These are integrity controls to preserve. They do not prove that every workflow validates business policy correctly.

### Function search-path advisor finding

The single function reported by the mutable-search-path advisor is `public.delivery_area_distance_km(numeric,numeric,numeric,numeric)`.

- It is `SECURITY INVOKER`, not `SECURITY DEFINER`.
- It is `IMMUTABLE`, `PARALLEL SAFE` and `STRICT`.
- Its body uses PostgreSQL built-ins and function arguments only; it does not query application tables.
- Its explicit ACL grants execution to `postgres` only.
- It currently has no function-level `search_path` setting, which is why the advisor reports it.

This is a hardening candidate, not evidence of a current privilege-escalation path. A future reviewed migration can pin `search_path = pg_catalog` for this built-in-only function and verify its existing call sites. Do not change it directly in production as part of this audit.

### Function ACL interpretation

The targeted ACL query confirmed that guest checkout and tracking functions explicitly grant execution to `anon` and `authenticated`, while administrative RPCs generally grant execution to `authenticated` and rely on in-function administrator checks. Some trigger functions retain default ACLs; trigger-returning functions cannot be invoked as ordinary PostgREST RPC endpoints, so advisor findings must be interpreted with the function return type and trigger attachment in view.

Examples of intended public entry points include `place_customer_order`, `place_customer_order_eft`, `get_customer_order_status`, and `get_checkout_fee_quote`. Their grants should be narrowed only as part of a coordinated API replacement that preserves guest checkout and tracking. The next security pass must build a complete matrix of function signature, owner, SECURITY DEFINER state, search path, effective grants, caller identity validation, and application call sites before changing any ACL.

### Checkout-related indexes

The order and product tables have primary-key and uniqueness indexes, but Supabase advisors still report missing indexes for some foreign keys and unused indexes in the broader schema. Index work should be driven by actual checkout, order-history, merchant workspace and dispatch query plans. Do not bulk-add every advisor suggestion or remove indexes solely because current counters show zero usage.


## Additional catalog snapshot: schemas, storage and API table grants

Further read-only catalog queries confirmed:

- `public` is owned by `pg_database_owner`; `private` is owned by `postgres`.
- The `anon` role does not have USAGE on `private`; `authenticated` does. The project should continue to keep `private` outside the exposed PostgREST schema list.
- The only public-schema sequence returned by `pg_sequences` is `orders_order_number_seq` (bigint, starts at 1, increments by 1, no cycle, cache 1).
- No views were returned in `public` or `private`.
- The application enums are `account_role`, `order_status`, and `payment_status`; the live generated TypeScript types match their labels.
- The `driver-documents` Storage bucket is private, limited to 10 MiB and PDF/JPEG/PNG. Its five object policies restrict reads to applicants/admins and uploads to an applicant's own pending application.
- The `merchant-product-images` bucket is public-read, limited to 5 MiB and JPEG/PNG/WebP. Upload/update/delete policies require the authenticated user's path and ownership of the referenced store.

### Confirmed excess API-role table privileges

A targeted query found that both `anon` and `authenticated` have `REFERENCES`, `TRIGGER`, and `TRUNCATE` table privileges on:

- `public.merchant_applications`
- `public.platform_financial_settings`

Neither role needs these table-level privileges for the current application workflows. This is a concrete least-privilege remediation candidate. It must be removed through a reviewed migration after checking all table grants and default privileges in staging. Do not change it directly in production from this audit, and do not confuse this finding with the ordinary `service_role` privileges.

The public table grant inventory is not yet a complete grant dump: default privileges, column-level grants, sequence grants, schema privileges, function ACLs and grants on platform-managed schemas still need to be included in the canonical export/reconciliation.


## Fresh function exposure classification (2027-01-01)

A second read-only catalog query classified all public SECURITY DEFINER functions for which the anon role has effective EXECUTE privilege by PostgreSQL return type.

The advisor's 17-function count separates into:

- **12 RPC-capable functions:** cancel_customer_order(uuid,text), get_checkout_fee_quote(text,integer), get_customer_order_status(uuid), get_daily_best_sellers(text,integer), get_delivery_fee_for_area(text), get_public_eft_bank_details(), get_store_service_area_availability(text), merchant_is_approved(uuid), place_customer_order_eft(...), place_customer_order(...), resolve_delivery_area_fee_id(text), and store_can_deliver_to_area(uuid,text).
- **5 trigger-returning functions:** enforce_merchant_store_limit(), enforce_order_delivery_radius(), enforce_store_service_area_radius(), handle_new_auth_user(), and set_store_delivery_area_from_application(). These are trigger entry points, not ordinary PostgREST RPC endpoints. Their default/effective execute privilege should still be reconciled in the baseline, but the advisor count must not be described as 17 independently callable REST APIs.

The 12 RPC-capable functions are not all equivalent. Guest checkout, guest tracking and cancellation endpoints use a UUID guest-access token as a bearer capability; other endpoints expose public catalog, bank-detail or service-area information. Their public access may be intentional, but the token lifecycle, output fields, abuse controls and function body must be reviewed individually. In particular:

- get_customer_order_status(uuid) returns delivery PIN data for active delivery states. This is consistent with the current customer tracking design but remains coupled to the plaintext PIN field described above.
- cancel_customer_order(uuid,text) locks the order row and checks the guest token. It permits cancellation before EFT verification and applies the existing 15-minute and verified-payment conditions before a refund request for eligible paid orders. Preserve these rules when replacing the endpoint.
- place_customer_order_eft(...) delegates to the legacy order RPC, then updates order status, payment and ledger state. Its multi-step logic is transactionally executed within the function call, but it still calculates delivery fees through the legacy area-based order path.
- The public fee and availability functions expose legacy area-based behaviour. They should be retired or adapted only alongside the new distance-quote API so checkout and marketplace availability do not break.

All 12 RPC-capable functions currently have a configured function-level search path, but the actual paths vary. Every replacement privileged function should use a minimal fixed path and schema-qualify application objects. This classification does not establish that every function is safe; it narrows the review from an undifferentiated advisor count to concrete callable entry points and trigger-only functions.

No grants, function definitions, or database objects were changed during this inspection.


## Default privilege reconciliation finding (2027-01-01)

A targeted read-only query of pg_default_acl found a material default-privilege configuration that was not visible from the existing-object ACL inventory:

- For objects created by role supabase_admin in schema public, the recorded default ACL grants anon, authenticated and service_role all table privileges (including SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES and TRIGGER), sequence privileges, and function EXECUTE.
- For objects created by role postgres in schema public, default privileges for tables grant anon and authenticated TRUNCATE, REFERENCES and TRIGGER (plus service_role's listed privileges); functions and sequences default to postgres only.
- The separate storage defaults and Supabase-managed schemas have their own ACLs and must not be collapsed into application-schema defaults.

This is a prospective privilege risk: default ACLs affect objects created in the future by the relevant owner role. They do not automatically grant these permissions on every existing public table. Current table ACLs were queried separately and show that the two previously identified tables merchant_applications and platform_financial_settings have anon/authenticated TRUNCATE, REFERENCES and TRIGGER privileges. The effective impact of each privilege is also constrained by RLS and object ownership, but RLS is not a substitute for removing unnecessary table-level capabilities.

Before changing any default ACL, identify which deployment/migration role creates application objects and whether Supabase platform operations rely on these defaults. Reconcile the default ACL entries by creator role and schema in staging, test future table/function creation, and prepare narrowly scoped ALTER DEFAULT PRIVILEGES statements. Do not issue a blanket REVOKE or change production defaults from this read-only finding alone.

This finding raises the priority of migration-baseline reconciliation: the baseline must record not only current object ACLs but also default ACLs and the effective role used by the migration runner. No privileges were modified.
