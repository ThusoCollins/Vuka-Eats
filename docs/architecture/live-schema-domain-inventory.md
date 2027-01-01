# Dash Express live schema and domain ownership inventory

**Source:** Read-only Supabase catalog inspection of project `agcsxakvhsxwftrmemyz` on 2027-01-01.  
**Scope:** The 38 tables in the `public` schema. This is an inventory and proposed ownership map, not a schema dump or migration baseline.

## 1. Executive observations

- 38 public tables were returned by Supabase's verbose table inventory.
- All 38 public tables have row-level security enabled.
- The application schema contains identity, marketplace, ordering, payments, dispatch, delivery, finance, onboarding, delivery-area administration and notification concerns.
- Several tables have cross-domain foreign keys. These are legitimate relational dependencies, but application code should still access another domain through explicit use-case contracts rather than duplicating its business logic.
- The public schema inventory is not a full database dump. It does not fully capture function bodies, triggers, policies, grants, indexes, sequences, views, extensions, storage policies or all schema objects.

## 2. Proposed domain ownership

The groupings below are proposed logical ownership boundaries. They do not imply that tables should be moved into separate PostgreSQL schemas immediately.

### Identity and access

| Table | Responsibility |
|---|---|
| `users` | Application identity, role and active/suspension state |
| `customer_profiles` | Authenticated customer profile |
| `customer_addresses` | Saved and order-linked delivery addresses |
| `staff_account_status_events` | Staff suspension/reactivation audit |

### Marketplace and catalogue

| Table | Responsibility |
|---|---|
| `merchants` | Merchant business identity and approval |
| `stores` | Store identity, publication, availability and delivery configuration |
| `store_hours` | Store operating schedule |
| `products` | Store-owned catalogue items |
| `product_categories` | Product taxonomy |
| `product_options` | Product customisation options |

### Ordering

| Table | Responsibility |
|---|---|
| `orders` | Order aggregate, state, totals, delivery and tracking fields |
| `order_items` | Immutable product/price/quantity snapshots |
| `order_events` | Order state transition history |

### Payments and refunds

| Table | Responsibility |
|---|---|
| `payments` | Payment attempt and EFT verification state |
| `order_refunds` | Refund request, approval and settlement record |
| `eft_bank_settings` | EFT payment instruction configuration |

### Dispatch and delivery

| Table | Responsibility |
|---|---|
| `drivers` | Driver account and availability |
| `deliveries` | Driver assignment and fulfilment timestamps |
| `driver_applications` | Driver onboarding/review |
| `driver_documents` | Private driver verification documents |

### Finance and settlement

| Table | Responsibility |
|---|---|
| `commissions` | Commission records |
| `payouts` | Legacy/general payout records; reconcile usage before extension |
| `order_financial_ledger` | Per-order financial allocation and state |
| `driver_earnings` | Driver earning and payout state |
| `merchant_payouts` | Merchant payout batches |
| `merchant_payout_items` | Orders included in a merchant payout |
| `platform_financial_settings` | Service-fee and driver-earning configuration |

### Delivery geography and pricing

| Table | Responsibility |
|---|---|
| `service_areas` | Legacy/base service-area catalogue |
| `delivery_area_fees` | Delivery area and fee configuration |
| `delivery_area_aliases` | Normalised alternative area names |
| `store_service_areas` | Store-specific area request and approval state |
| `store_service_area_events` | Store-area lifecycle audit |
| `store_delivery_area_exclusions` | Store-specific exclusions |
| `store_delivery_area_configuration_events` | Store location/radius/area configuration audit |

### Onboarding and notifications

| Table | Responsibility |
|---|---|
| `merchant_applications` | Merchant onboarding and review |
| `merchant_notifications` | Merchant-facing notifications |
| `delivery_area_admin_notifications` | Delivery-area administration notifications |
| `delivery_area_admin_notification_reads` | Per-admin notification read state |

## 3. Cross-domain relationship hotspots

These relationships need explicit transaction ownership and contract documentation:

- `orders` references customer identity, store and address; it is also referenced by items, payments, deliveries, order events, commissions, ledger, driver earnings, payout items and refunds.
- `order_financial_ledger` references both order and merchant; merchant payout items reference the ledger's order key.
- `deliveries` connects order and driver. Driver assignment must remain protected against concurrent acceptance.
- `products` belong to stores and are snapshotted into order items. Order creation must atomically validate availability/stock and write the snapshots.
- `store_service_areas` connects stores to central delivery-area fee configuration, with separate event and exclusion records.
- `merchant_applications` can link to both a merchant and a store after review. The onboarding workflow must preserve ownership and store-count constraints.
- `customer_addresses` can be user-owned or used by an order; guest checkout behaviour must be reviewed before changing ownership constraints.

## 4. Important schema design questions

These are investigation items, not immediate DDL instructions:

1. **Legacy vs current payout models:** `payouts`, `merchant_payouts`, `merchant_payout_items` and `driver_earnings` coexist. Establish which paths are active, whether `payouts` is legacy, and how reconciliation is performed before consolidating anything.
2. **Multiple financial representations:** `commissions`, `order_financial_ledger`, `driver_earnings` and payout records overlap in financial meaning. Define the ledger as the source of truth and document derived/settlement records, but do not remove historical tables without data reconciliation.
3. **Guest checkout and address ownership:** `orders.customer_id` is nullable, while `address_id` references `customer_addresses`. Verify how guest addresses are inserted, retained and protected before altering constraints.
4. **Delivery PIN fields:** the live orders table inventory includes both `delivery_pin_hash` and `delivery_pin`. Inspect the live function and trigger references, determine whether plaintext is populated, and remove any redundant/plaintext storage only through a tested migration with a safe rollout.
5. **Store area configuration:** both `service_areas` and `delivery_area_fees` exist, alongside store-specific service areas and radius logic. Document which is authoritative for each workflow before deprecating any legacy field/table.
6. **Monetary units:** amounts are generally stored as integer cents. Keep API contracts explicit about cents and currency; never use floating-point money values.
7. **Audit coverage:** confirm which sensitive state changes create immutable audit events and whether every administrator action records actor, reason and timestamp.

## 5. Database-to-domain operation ownership

The live public function inventory includes the following families:

- Identity: account-type exclusivity, customer account checks, profile operations.
- Marketplace: store-area availability, delivery eligibility, public fee quote, store approval/publication.
- Ordering: checkout creation, tracking, cancellation, customer order history, merchant order transitions.
- Payments: EFT verification, refund approval/settlement, public EFT instructions.
- Dispatch/delivery: driver workspace, availability, acceptance, status progression, PIN verification.
- Finance: ledger, earnings, merchant settlements, payout marking and financial configuration.
- Administration: staff status, merchant/driver/store review, delivery-area and radius management.
- Triggers: role exclusivity, merchant store limit, delivery-radius enforcement and store-area radius enforcement.

A separate generated RPC contract inventory must record each function's full signature, return shape, grants, SECURITY DEFINER setting, search_path, caller identity checks, tables touched and test coverage. Function names alone are not a sufficient API contract.

## 6. Next required artefacts

Before the first production schema change:

1. Canonical schema-only dump including functions, triggers, policies, grants, indexes, constraints, views, types, sequences and extensions.
2. Reconciliation report mapping every repository SQL file to the current live object definition and identifying obsolete/conflicting versions.
3. Explicit migration baseline and disposable/staging database.
4. Data model decision record for payout/ledger, guest addresses, delivery PIN storage and delivery-area source of truth.
5. Integration test suite for all existing order, payment, merchant, driver, delivery and refund invariants.

## 7. Safety boundary

This inventory was collected using read-only metadata queries. No production schema, data, policy, grant, Auth setting, storage policy or Edge Function was changed. It is not safe to generate a baseline migration solely from this table listing or from TypeScript database types.
