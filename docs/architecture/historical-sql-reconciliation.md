# Historical SQL and generated-type reconciliation

**Branch:** `engineering/production-foundation-cleanup`  
**Live project:** Vuka Eats Supabase `agcsxakvhsxwftrmemyz`  
**Review date:** 2027-01-01  
**Method:** Read repository SQL files and compare generated type contracts against a fresh live Supabase type generation. Live catalog inspection remained read-only.

## 1. Confirmed result: public generated types match live

The committed `src/integrations/supabase/database.types.ts` was compared with a fresh Supabase-generated type definition for schemas `public` and `private`.

- All **38 public tables** in the repository type snapshot match the live generated public schema exactly, including Row/Insert/Update shapes, relationships, RPC signatures, enums and the PostgREST version marker.
- All public function names/signatures in the generated public type contract match the fresh live generation.
- The only discovered type-snapshot omission was the private-schema function `private.create_order_refund_request(p_order_id uuid, p_reason text)`. The generated type file has now been regenerated from the live `public` and `private` schemas and includes that function.
- The public schema type section is byte-for-byte identical to the fresh live generated public section after the regeneration.
- This verifies the generated TypeScript API type contract for the included schemas. It is **not** a complete database dump: it does not prove parity for function bodies, object ownership, grants, RLS policy expressions, triggers, indexes, sequences, storage policies, Auth configuration or Edge Function code.

The type refresh was committed separately. No live database changes were made.

## 2. Historical SQL inventory

The branch contains **45 SQL files**. They must be treated as historical implementation records, not a migration queue. Their names and Git order do not establish which version was applied or which version is currently deployed.

### Bootstrap and audit

- `database-schema.sql` — starter schema. Its own header says it is not production-ready; it predates the later marketplace, checkout, delivery, finance and onboarding extensions.
- `supabase/audit/production-audit.sql` — read-only catalog audit query; not a schema migration.

### Identity, customer and onboarding

- `account-type-exclusivity-migration.sql`
- `customer-account-migration.sql`
- `customer-account-role-separation-migration.sql`
- `customer-account-delivery-pin-release-hardening-migration.sql`
- `customer-profile-migration.sql`
- `driver-onboarding-migration.sql`
- `merchant-onboarding-migration.sql`
- `staff-account-management-migration.sql`
- `guest-existing-account-email-migration.sql`

### Marketplace, catalogue and store administration

- `marketplace-public-listings-migration.sql`
- `merchant-dashboard-migration.sql`
- `merchant-multi-store-limit-migration.sql`
- `store-review-migration.sql`
- `daily-best-sellers-migration.sql`
- `global-daily-best-sellers-migration.sql`

### Ordering, checkout and customer order lifecycle

- `customer-orders-migration.sql`
- `customer-order-timeline-migration.sql`
- `order-timeline-restoration-migration.sql`
- `customer-order-notifications-migration.sql`
- `customer-order-cancellation-migration.sql`
- `customer-cancellation-window-order-created-at-migration.sql`
- `public-tracking-payment-reference-hardening-migration.sql`

### Delivery geography, dispatch and proof of delivery

- `delivery-area-fees-migration.sql`
- `initial-vhembe-delivery-area-catalogue-migration.sql`
- `delivery-area-centre-workflow-migration.sql`
- `hybrid-delivery-area-management-migration.sql`
- `radius-based-delivery-eligibility-migration.sql`
- `driver-fulfilment-migration.sql`
- `proof-of-delivery-migration.sql`
- `delivery-pin-tracking-migration.sql`
- `delivery-pin-release-migration.sql`

### EFT, finance, refunds and settlements

- `marketplace-revenue-settlement-migration.sql`
- `fixed-service-fee-migration.sql`
- `financial-dashboard-support-migration.sql`
- `manual-eft-payments-migration.sql`
- `eft-initial-timeline-correction-migration.sql`
- `eft-order-total-correction-migration.sql`
- `merchant-settlement-migration.sql`
- `driver-batch-payout-migration.sql`
- `order-cancellation-refunds-migration.sql`
- `refund-service-fee-exclusion-migration.sql`
- `customer-refund-request-workflow-migration.sql`

### Explicitly deprecated

- `merchant-commission-migration.sql` — explicitly states “DEPRECATED: Do not run” and that the old commission proposal was replaced by the marketplace revenue and settlement model. It must never be replayed.

## 3. Confirmed redefinition and supersession hazards

Repository inspection found multiple files that redefine the same RPCs. The following list identifies concrete collision families; it is not an inferred execution order.

| Function family | Files with competing definitions | Integration implication |
|---|---|---|
| `public.place_customer_order` | `customer-orders`, `delivery-area-fees`, `delivery-pin-tracking`, `proof-of-delivery`, `hybrid-delivery-area-management` | The active live definition must be the source of truth. Do not select a version by filename or replay older definitions. |
| `public.get_customer_order_status` | `customer-orders`, `customer-order-timeline`, `delivery-pin-tracking`, `delivery-pin-release`, `manual-eft-payments`, `order-timeline-restoration`, `customer-refund-request-workflow`, `public-tracking-payment-reference-hardening` | Tracking includes timeline, payment-reference, refund and PIN-release behaviour. A replacement must preserve all intended fields and release rules. |
| `public.get_checkout_fee_quote` | `marketplace-revenue-settlement`, `fixed-service-fee`, `hybrid-delivery-area-management` | The live version is still area-fee based. The road-distance quote must replace it only after server-side quote persistence and atomic order consumption are ready. |
| `public.place_customer_order_eft` | `manual-eft-payments`, `eft-initial-timeline-correction`, `eft-order-total-correction` | Preserve pending-payment state, payment record, EFT reference, timeline and ledger behaviour in one transaction. |
| `public.merchant_get_orders` | `customer-orders`, `driver-fulfilment`, `staff-account-management` | Merchant ownership, account suspension and delivery state filtering need to remain correct. |
| `public.merchant_get_store_service_areas` | `hybrid-delivery-area-management`, `radius-based-delivery-eligibility` | The radius-aware final implementation must be reconciled with area approval/exclusion state. |
| `public.store_can_deliver_to_area` and `public.get_store_service_area_availability` | `hybrid-delivery-area-management`, `radius-based-delivery-eligibility` | Serviceability is a separate business decision from road-distance fee calculation. |
| `public.cancel_customer_order` | `customer-order-cancellation`, `order-cancellation-refunds`, `customer-refund-request-workflow`, `customer-cancellation-window-order-created-at` | Preserve the current cancellation window, payment verification, merchant response and refund workflow. |
| `public.driver_update_delivery_status` and `public.driver_verify_delivery_pin` | `driver-fulfilment`, `delivery-pin-tracking`, `proof-of-delivery` | Driver assignment, delivery state, PIN verification and proof-of-delivery rules are coupled. |
| `private.create_order_refund_request` | `order-cancellation-refunds`, `refund-service-fee-exclusion` | Refund amount exclusions and immutable financial records must be preserved. |

Other redefinitions exist for store approval, driver workspace, financial settings, best-seller queries and driver payout marking. These also require a live function-definition comparison before any change.

## 4. Live schema reconciliation state

| Object group | Current evidence | Status |
|---|---|---|
| Public tables and public RPC type signatures | Fresh generated Supabase types compared with committed generated types | **Matched** |
| Private function type signatures | Fresh generation includes `create_order_refund_request`, now added to committed types | **Matched for generated type declarations** |
| Order/EFT/quote function bodies | Read-only live definitions inspected for current checkout and financial trigger path | **Partially reconciled; detailed findings in live order-flow audit** |
| Triggers | Catalog inventory and key order/finance/delivery trigger definitions inspected | **Partially reconciled** |
| RLS policies and execute grants | Advisor snapshot and targeted policy/grant queries | **Partially reconciled; full per-object matrix still required** |
| Indexes and foreign-key coverage | Advisor findings plus catalog inventory | **Not yet fully reconciled against historical SQL** |
| Sequences, views, enum/type ownership and comments | Not yet captured in a canonical schema-only export | **Outstanding** |
| Storage policies and bucket metadata | Prior targeted read-only audit | **Partially documented; export still required** |
| Auth settings and deployed Edge Function source/config | Prior audit inventory only | **Not part of generated database types; independent reconciliation required** |

## 5. What this review rules out

- Do not replay all 45 SQL files in alphabetical order.
- Do not assume the latest file in Git is the deployed definition.
- Do not mark historical files as applied based on matching object names.
- Do not use `database-schema.sql` as a production baseline.
- Do not treat generated TypeScript parity as proof of full schema parity.
- Do not replace the live checkout RPC until the route quote can be persisted and consumed atomically with order, EFT payment, event and financial ledger writes.

## 6. Next engineering actions

1. Obtain the canonical schema-only export using the supported Supabase CLI `db dump` workflow, after verifying CLI version and flags. This environment's prior local clone attempt failed because network DNS was unavailable; the GitHub connector is currently sufficient for repository inspection but not for producing a local `pg_dump` artifact.
2. Compare exported live DDL against every historical SQL file and classify objects as live-and-matching, live-but-different, repository-only, or live-only.
3. Reconcile object ownership, SECURITY DEFINER grants, fixed search paths, RLS policies, triggers, indexes, sequences, extensions and storage policies.
4. Establish a faithful staging database from the verified live schema. A blank Supabase branch is not a staging clone.
5. Create the baseline and new quote/order migrations only after the staging baseline procedure has been tested.
6. Implement and test the atomic quote-consuming EFT order transaction, then integrate the frontend checkout.
7. Merge PR #40 only after its current head passes the repository's required CI and review checks. Deployment remains a separate release decision.

**No production database changes were made during this reconciliation.**
