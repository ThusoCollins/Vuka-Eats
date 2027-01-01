# Distance delivery quote and atomic EFT order placement

## Implementation status

The feature is implemented in `main` behind a disabled production feature flag:

- Server-side quote orchestration in `src/modules/delivery-pricing/delivery-quote-service.js`.
- Local migrations for private quote persistence, versioned pricing policy, verified pickup locations, atomic EFT order placement and server-only read APIs.
- `delivery-checkout` Supabase Edge Function for guest/account quote creation and order placement.
- Browser checkout integration with explicit delivery-pin confirmation, server-calculated road distance and an atomic order request.
- A build-time feature flag, `VITE_DISTANCE_CHECKOUT_ENABLED`, which defaults to `false`. With the flag disabled, the existing area-fee/EFT path remains active. The new path does not fall back to area fees when enabled and unavailable.

The local migration set has been applied to a fresh local Supabase stack. The database suite currently passes 111 pgTAP assertions, including a synthetic guest EFT checkout, idempotent retry, stock decrement, fee/ledger snapshots, pickup-location version enforcement, stale menu price, wrong guest session, expiry and stale policy rejection. The JavaScript unit suite, Vite production build and Edge Function type-check are also part of CI.

**Nothing in this implementation has been deployed to or written to the live Supabase project.** The production feature flag must remain off until the release gates below are complete.

## Trust boundaries

The browser may submit:
- Store ID.
- An owned saved address ID, or a customer-entered address and customer-selected destination pin.
- Product IDs, quantities and selected options.
- An opaque quote ID for order placement.
- Customer contact and delivery-instruction fields.
- A guest checkout capability token, held in session storage.

The destination pin is untrusted customer input. The Edge Function validates WGS84 coordinate ranges, requires an explicit confirmation state, and checks serviceability against the verified pickup point and approved radius. The browser must never submit authoritative store pickup coordinates, product prices, subtotal, route distance or duration, delivery/service/total fee, quote expiry, pricing-policy version or context fingerprints.

The Edge Function authenticates a registered customer using the Supabase JWT. Guest checkout uses a high-entropy capability token; only its SHA-256 hash is persisted in the guest-session table. A guest capability is not a customer account and cannot access staff portals.

When HeiGIT is configured, the server sends only the store and destination coordinate pairs to its Directions API; customer names, phone numbers, email addresses and street-address text are not sent to the routing provider. Precise home coordinates can still be personal information, so review the privacy notice and applicable data-protection requirements before enabling this provider for customers.

## Quote creation

The `delivery-checkout` Edge Function:

1. Authenticates the customer or resolves the guest checkout capability.
2. Loads the store and verifies merchant approval, publication review, publication and open status.
3. Loads the pickup point from `private.verified_store_locations`; it does not use unverified legacy store coordinates as the authoritative pickup point.
4. Loads an owned saved address or validates the submitted delivery address and explicitly confirmed destination pin.
5. Loads product names, prices, stock and availability from the database. The basket must contain unique products from one store. Missing, duplicated, stale or unavailable product rows fail closed.
6. Resolves the delivery area and checks its active status, approved store-area relationship and administrative exclusions. It checks the actual customer pin against the store's approved straight-line service radius. This serviceability check is separate from pricing; area-centre fee values do not determine the delivery price.
7. Requests a driving route through a configured server-side provider adapter. The current adapters support an OSRM-compatible endpoint and the HeiGIT-hosted openrouteservice Directions API. The HeiGIT key is only read by the Edge Function and is never sent to the browser. There is no straight-line fallback for fee calculation.
8. Loads the active versioned policy through a service-role-only RPC and calculates delivery, service and total amounts in integer cents.
9. Persists a short-lived private quote containing its complete snapshots and fingerprints.
10. Returns the opaque quote ID, amounts, routed distance, route duration and expiry to the browser.

The fixed marketplace service fee remains R10 (1,000 cents). It is separate from the road-distance delivery fee and is not a percentage. The current driver-earnings snapshot remains R20 per completed delivery; the order ledger test checks the corresponding delivery margin.

## Local persistence and server APIs

The working migration set contains these core objects:

- `private.delivery_quotes`: quote ownership (registered user or guest session), store, delivery area, destination/pickup/basket snapshots, fingerprints, policy version, route provider/distance/duration, fee components, issue/expiry/consumption timestamps and associated order.
- `private.verified_store_locations`: administrator-verified pickup coordinates, verification reference, verifier, timestamp and monotonically increasing location version.
- `private.delivery_pricing_policies`: versioned base fee, per-kilometre rate, minimum/maximum fee, billing increment and fixed service fee.
- `private.order_delivery_snapshots`: immutable order-level pickup/destination and route/pricing provenance.
- `public.get_active_delivery_pricing_policy()`, `public.get_verified_store_location(uuid)` and `public.get_distance_delivery_quote(uuid,uuid,uuid)`: service-role-only read APIs.
- `public.persist_distance_delivery_quote(jsonb)`: service-role-only quote persistence.
- `public.place_distance_priced_eft_order(...)`: service-role-only atomic EFT order transaction.

Private quote tables are not directly exposed to browser roles. The new quote read APIs are explicitly restricted to `service_role`. A database trigger checks that the pickup-location version in the quote snapshot still matches the active verified location both when a quote is inserted and when it is consumed.

## Atomic order placement

The Edge Function calls `public.place_distance_priced_eft_order`. That transaction:

1. Locks the quote row and checks ownership, expiry and consumption state.
2. Checks the active pricing-policy version.
3. Rechecks store orderability, verified pickup location, approved delivery-area relationship and exclusions.
4. Rechecks the actual destination against the approved service radius and the quote's pickup-location version.
5. Locks/re-reads products, prices, availability and finite stock; rejects stale basket contents.
6. Reconciles the quote's subtotal, delivery fee, fixed R10 service fee and total.
7. Creates the customer address snapshot, order, order items, pending manual-EFT payment, order event, financial ledger and immutable delivery snapshot.
8. Consumes the quote and associates it with the order in the same transaction.

A retry of the same consumed quote returns the original order rather than decrementing stock or creating a second payment/order. The integration test exercises this behaviour.

The existing `place_customer_order_eft` RPC remains the active legacy path while the feature flag is off. It is not called from the new distance-quote service.

## Local testing

1. Start the local Supabase stack and configure the local frontend URL/key as described in [supabase/README.md](../../supabase/README.md).
2. Configure a local routing provider in `supabase/functions/.env.local`. For the HeiGIT adapter, create a key at `https://account.heigit.org/`, set `ROUTING_PROVIDER=heigit` and `HEIGIT_API_KEY`. Alternatively, configure an OSRM-compatible endpoint you control with `ROUTING_PROVIDER=osrm` and `OSRM_ROUTING_BASE_URL`.
3. Serve the function locally with `supabase functions serve delivery-checkout --env-file supabase/functions/.env.local`.
4. Set `VITE_DISTANCE_CHECKOUT_ENABLED=true` in local `.env.local`, restart Vite and test the guest/account checkout flows against synthetic data only.
5. Keep the flag false in all production builds until the production cutover is explicitly approved.

The function requires `OSRM_ROUTING_BASE_URL` and `DASH_EXPRESS_ALLOWED_ORIGINS`. The Supabase CLI provides the local Supabase URL and service credentials when serving functions. Do not commit function environment files or service-role credentials.

## Production release gates

Before enabling the feature in production:

1. Complete a canonical schema-only export of the live project and reconcile it with the catalog-derived local baseline, historical SQL and generated types. The repository's export helper is read-only and stores its output in a Git-ignored local directory.
2. Restore/test the reconciled baseline in an isolated local database and review all DDL, RLS, grants, default privileges, triggers and function dependencies. The live migration ledger is empty; historical root-level SQL files are not a safe migration sequence.
3. Review and approve actual commercial distance-pricing values. The integration-test policy values are synthetic and must never be copied to production.
4. Verify the pickup coordinates and radius for every production store. Existing store coordinates and customer test coordinates are not evidence of verified locations.
5. The HeiGIT adapter is available as a no-subscription prototype option. HeiGIT's public Standard API allows commercial usage, with a documented default quota of 2,000 directions requests per day and 40 per rolling minute; the public service does not provide an SLA. The returned routing results carry CC-BY-SA 4.0 licensing conditions. Confirm attribution, data handling and current account terms before production use. A self-hosted OSRM-compatible service remains an alternative but requires hosting and maintenance. No paid provider or subscription is authorised by this implementation.
6. Deploy the reviewed migrations and Edge Function, configure the service-role environment, CORS origins and routing endpoint, and verify function permissions.
7. Run production-safe smoke tests covering guest/account quote creation, stock contention, stale prices, policy changes, quote expiry, concurrent retries, EFT pending state, tracking, cancellation, refunds and driver earnings.
8. Enable `VITE_DISTANCE_CHECKOUT_ENABLED` only in a release after all preceding gates pass.

No paid Supabase branch, project, upgrade or third-party service is required for the current local engineering work. Do not apply the new migrations directly to production or enable the feature flag merely because local CI passes.
