# Distance delivery quote and order-placement contract

## Status

The server-side quote orchestration, Supabase persistence migration, server-only read RPCs, trusted `delivery-checkout` Edge Function and browser quote/order integration are implemented in the working branch. The Edge Function and migrations have not been deployed to the live Supabase project.

The checkout cutover is protected by the explicit build-time flag `VITE_DISTANCE_CHECKOUT_ENABLED`, which defaults to `false`. With the flag disabled, the existing area-fee quote and manual-EFT order RPC remain active. The flag must not be enabled in a release until the reviewed production schema migration, verified pickup locations, active pricing policy, routing endpoint, Edge Function secrets/deployment and integration tests are complete.

This is a controlled migration path. The legacy checkout remains available until the new server-side route is proven operational; the new path does not silently fall back to area-based fees if distance pricing is enabled and fails.

## Trust boundaries

The browser may submit only:
- Store ID.
- A saved address ID for an authenticated customer, or a complete guest delivery address and an explicitly confirmed map pin.
- Product IDs and quantities.
- An opaque quote ID when placing the order.

The browser must not submit authoritative pickup or delivery coordinates, product prices or subtotal, route distance or duration, delivery/service/total fee, quote expiry, pricing policy version or context fingerprints.

The Edge Function must derive caller identity from the verified Supabase JWT. Guest access must use a high-entropy guest checkout capability with a narrowly scoped lifetime and no customer account privileges.

## Quote creation

The Edge Function must:

1. Authenticate the customer session or validate the guest checkout capability.
2. Load the requested store and verify publication, approval, opening status and current orderability.
3. Load the store pickup point from a dedicated verified-location record. Do not trust legacy stores.latitude / stores.longitude fields until explicitly verified by an authorised administrator. Test fixtures are never production location records.
4. Resolve the customer destination from an owned saved address or a newly submitted guest address and pin. Require an explicit confirmation event and validate WGS84 ranges.
5. Load all product prices, stock and availability from the database. Reject mixed-store baskets and stale/unavailable products. The adapter must return an explicit non-negative integer stock quantity for finite-stock products, or explicit `null` for products that are not stock-tracked; an omitted or malformed stock value fails closed.
6. Apply current serviceability rules independently of pricing. Approved coverage and operational restrictions determine whether a route can be served; locality fee tables do not determine the fee.
7. Request a driving route from the configured server-side routing provider. Do not fall back to straight-line distance when the provider fails.
8. Load the active pricing policy from server-only configuration, calculate amounts in integer cents, and persist a quote with a short expiry.
9. Return only an opaque quote ID, display amounts, route distance, route duration and expiry to the browser.

The quote service in src/modules/delivery-pricing/delivery-quote-service.js implements the orchestration boundary. Its loaders and repository are dependency-injected so a future database adapter cannot accidentally treat browser values as authoritative.

## Persistence model

Create a dedicated private.delivery_quotes table in the reconciled migration stream. It should include:

- id uuid primary key
- quote_owner_user_id uuid null references auth.users(id)
- guest_checkout_id uuid null (reference a dedicated guest checkout capability table; never store a raw bearer secret)
- store_id uuid not null references public.stores(id)
- address_id uuid null references public.customer_addresses(id)
- destination_snapshot jsonb not null (normalised address and confirmed pin snapshot)
- basket_snapshot jsonb not null (product IDs, quantities and server-read unit prices)
- destination_fingerprint text not null
- basket_fingerprint text not null
- pricing_policy_version text not null
- route_provider text not null
- route_distance_meters integer not null check (route_distance_meters > 0)
- route_duration_seconds integer not null check (route_duration_seconds > 0)
- subtotal_cents integer not null check (subtotal_cents >= 0)
- delivery_fee_cents integer not null check (delivery_fee_cents >= 0)
- service_fee_cents integer not null check (service_fee_cents = 1000) -- existing fixed R10 marketplace service fee
- total_cents integer not null check (total_cents >= 0)
- issued_at timestamptz not null
- expires_at timestamptz not null
- consumed_at timestamptz null
- order_id uuid null references public.orders(id)
- created_at timestamptz not null default now()

Enforce exactly one owner mode (registered user or guest checkout capability), expires_at > issued_at, and a maximum lifetime of 15 minutes. Add indexes for owner/store lookup and unconsumed expiry cleanup. Enable RLS and keep this table in a non-exposed schema; browser roles must not have direct table access.

The persisted record must include the full quote snapshot, not only the fee, so the order can preserve its pricing provenance. Preserve both routed distance and routed duration, plus provider identity. The service fee remains the existing fixed R10 (1,000 cents); it is separate from the delivery-distance calculation and is not a percentage.

## Atomic order placement

Implement a private transactional database function called only by the trusted Edge Function's server-side database client. The function must:

1. Lock the quote row with FOR UPDATE.
2. Verify the quote exists, is unconsumed and unexpired using database time.
3. Verify the quote owner matches the authenticated user or guest capability.
4. Re-check store orderability and verified pickup location.
5. Re-check the address owner / guest destination capability and current confirmation state.
6. Re-read product prices, availability and stock; verify the basket snapshot and subtotal fingerprint.
7. Re-check serviceability against current approved coverage and restrictions.
8. Verify the quote's policy version remains active. If the policy changed, reject and require a new quote rather than silently charging the old policy.
9. Recalculate the total from persisted quote components and re-check integer arithmetic.
10. Create the order, immutable delivery destination snapshot, order items, payment row and financial ledger records.
11. Consume the quote and associate it with the new order in the same transaction.
12. Return the order ID, order number, tracking capability and EFT payment reference.

The existing place_customer_order_eft RPC is not safe to wrap with a separate quote-consumption call: that would create a race between validation and order creation. Do not call the old RPC from the new quote service. Port order creation logic into a new versioned transaction after reconciling all existing triggers, constraints, ledger calculations, status transitions and grants.

Add a unique constraint preventing more than one order from consuming the same quote. Idempotency keys must also prevent duplicate orders when the client retries after a network timeout.

## Order snapshots

The order must retain immutable snapshots of:
- Destination address and coordinates.
- Store pickup coordinates and their verification reference.
- Routed distance, routed duration and provider.
- Pricing policy version and each fee component.
- Quote issue/expiry timestamps and quote ID.
- Product name, unit price, quantity and line total.

The order must remain auditable even if a customer edits a saved address, a merchant changes a pickup point, a routing provider changes its road graph, or the platform changes pricing.

## Migration and release gate

The active Supabase project currently reports an empty migration ledger. A Supabase development branch created from that ledger would not contain the current live schema. Do not create a blank branch and mistake it for a staging copy.

Before any DDL or order-function cutover:
1. Produce a canonical schema-only dump of the active project, including schemas, extensions, enum types, tables, constraints, indexes, triggers, functions, grants, RLS policies, storage policies and sequences.
2. Reconcile the dump against all root-level SQL files and generated database types. Root SQL files are historical artefacts, not a migration sequence.
3. Create a reviewed baseline migration using the supported Supabase CLI workflow, then establish a staging database from that baseline.
4. Verify that staging schema and behaviour match the active project before applying the quote migration.
5. Test quote creation, stale basket rejection, changed destination rejection, policy changes, route-provider outage, quote expiry, concurrent duplicate order attempts, stock contention, EFT pending state, ledger snapshots, tracking and refunds.
6. Only after staging tests and explicit release approval should production migration and checkout cutover be considered.

## Current blockers

- No migration history is recorded in the active project.
- No canonical schema-only dump or verified staging baseline exists.
- Existing store coordinate columns have no verification metadata.
- Existing customer coordinates are not a reliable source of confirmed production pins.
- Production routing provider and commercial pricing policy are not configured.
- Existing checkout calls get_checkout_fee_quote and place_customer_order_eft, both of which retain area-fee behaviour.
- No quote persistence adapter or atomic order RPC has been deployed.

Do not mark distance pricing as live until every release gate above has passed.
