# Dash Express location, serviceability and dispatch architecture

**Status:** Target design approved for implementation planning; live schema inspection is read-only.
**Date:** 2027-01-01
**Repository:** `ThusoCollins/Vuka-Eats`
**Scope:** Customer destination capture, geocoding, store serviceability, delivery quotes, order destination snapshots, driver positioning and dispatch.

## 1. Decision

Replace the current area-string-first location flow with a location domain built around validated geographic points and governed delivery zones. Keep the application as a modular monolith on Supabase/PostgreSQL. Do not introduce microservices.

The authoritative question is not "does this text match an area name?" It is:

> Is this exact delivery point serviceable by this store under the store's currently approved delivery policy, and can the platform quote and fulfil that delivery?

The browser may collect and display location data, but it must not decide serviceability, fees, order destination integrity, driver eligibility or delivery completion.

## 2. Current-state findings (verified)

The active Supabase project was inspected read-only on 2027-01-01.

- `customer_addresses` already stores structured address fields (recipient, phone, address line, suburb, city, province, postal code, latitude, longitude and instructions). It permits nullable `user_id`, which is relevant to guest checkout.
- `customer_profiles` separately stores one address/area and optional coordinates. This is profile convenience data, not a proper multi-address model.
- The storefront currently stores a single area string and optional coordinates in browser `localStorage`. It asks the customer to type a town/suburb; GPS is optional. The location is not a durable, validated address record.
- Store records contain an address, latitude/longitude, a delivery radius (default 10 km), and legacy area fields.
- `delivery_area_fees` combines a named area, a fee and optional centre coordinates. `delivery_area_aliases` normalises alternative area names.
- `store_service_areas` represents store-to-area approval state; exclusions and audit events are separate tables.
- `service_areas` already has a `boundary_geojson` JSONB column, but the inspected project does not currently have the PostGIS extension enabled.
- Existing eligibility functions include `get_store_service_area_availability(text)`, `store_can_deliver_to_area(uuid,text)` and `store_delivery_area_eligibility(uuid,uuid)`.
- Current order validation does more than a centre-point check: the order trigger checks the store against the selected area's centre and, when both store and customer coordinates exist, checks the actual customer pin against the store's configured radius using Haversine straight-line distance. This is still a circular radius rule, not a point-in-polygon test or road-network route check. The store-to-area-centre check can reject an area even when an individual address within that area might otherwise be reachable.
- The live order-creation function resolves the customer-entered area string to `delivery_area_fees`, requires an active store-area relationship, takes the delivery fee from the shared area catalogue, inserts a `customer_addresses` row and links it by `orders.address_id`. It currently places the selected area into the address `city` field rather than filling a complete locality hierarchy. The order trigger enforces the straight-line radius described above. The inspected order schema does not contain a dedicated immutable geographic destination snapshot; the order relies on a linked address row.
- The `drivers` table contains approval and availability state but no current GPS position. Driver live-position handling must therefore be designed as its own capability, not inferred from the customer or store coordinates.

- The existing store, customer and delivery-area coordinates were supplied as test data and are not authoritative production geography. They must not be used to derive coverage boundaries, infer real customer locations, backfill the replacement model, or validate delivery eligibility. Treat legacy coordinates as disposable test fixtures; build and validate the new location system independently. Existing fee amounts and approval relationships are separate business configuration and should be preserved unless explicitly changed.

These findings establish that location data is split across profile, browser storage, address, store, area-fee and service-area concepts. The existing implementation is not yet a complete location-to-dispatch model.

## 3. Target domain model

### 3.1 Customer destination

A saved address is a structured record, not just a town name:

- Recipient name and contact phone.
- Address label (Home, Work, etc.).
- Address line and optional unit/complex/gate details.
- Locality hierarchy: suburb/village, town/city, province, postal code, country.
- Validated latitude/longitude (WGS84, decimal degrees).
- Optional delivery instructions.
- Geocoding provider/place identifier and validation metadata, where a provider is selected.
- Ownership for registered customers; a secure guest-address lifecycle for guest orders.

The address form should support:
1. Address/place search and selection (provider-backed autocomplete/geocoding).
2. Map pin placement and drag-to-refine.
3. Device GPS as an optional starting point, with explicit permission.
4. Manual address entry and coordinate entry as fallbacks.

A typed locality without a precise point may be saved as an incomplete address, but it must not be treated as precisely serviceable. The UI must explain when a pin or address refinement is required. Do not silently geocode to a town centre and pretend it is the customer's home.

Coordinates must be validated (latitude -90..90, longitude -180..180), normalised to WGS84 decimal degrees, and never swapped. South African DMS/decimal-comma input should be parsed explicitly if manual coordinate entry is supported; locale formatting must not leak into stored numeric values.

### 3.2 Canonical delivery zones

Use centrally governed geographic zones as the geographic serviceability catalogue. A zone has:

- Stable ID and display name.
- Polygon or multipolygon boundary in WGS84.
- Active/suspended status.
- Versioned geometry and administrative audit history.
- Optional locality aliases for search/display, not for the final eligibility decision.

Use PostGIS geometry/geography operations for point-in-polygon and distance checks after enabling and verifying the extension in a controlled environment. Store canonical geometry in a spatial column and add a GiST index. Do not use a zone centroid as the customer destination.

A zone can be a village, suburb, town section or another operational delivery area. It should not be limited to a city boundary. The zone boundary must be drawn/imported and reviewed; do not invent polygons from place names or arbitrary circles.

### 3.3 Store service coverage

A store's coverage is a relationship between a store and one or more canonical zones. Each relationship has:

- Request/approval lifecycle (pending, active, suspended, rejected/restricted, removed).
- Store-specific enablement and any approved delivery-radius cap.
- Store-specific delivery-fee override if the business later needs it; otherwise use a governed zone default.
- Effective dates/status and audit actor/reason.
- Administrative exclusions/restrictions.

The current owner-request/admin-approval workflow remains. Admin suspension takes effect immediately and is audited; an admin can restore a zone. Existing default radius (10 km), admin-adjustable radius and manual exclusions are preserved as transitional policy controls, but radius is a secondary guardrail—not the primary geographic model.

### 3.4 Serviceability decision

Create one authoritative server-side operation that accepts `store_id` and a validated destination point (or a securely referenced address) and returns a structured decision:

- `is_serviceable`
- `reason_code` (zone inactive, store not approved for zone, outside boundary, radius cap exceeded, store closed/unpublished, invalid destination, etc.)
- matched zone and coverage relationship IDs
- straight-line distance for diagnostics
- routed distance/ETA only when a routing provider is configured and returns a valid route
- quote inputs/version used

The same domain operation must be used by restaurant availability, basket/checkout, final order creation and dispatch eligibility. Do not maintain separate subtly different eligibility rules in homepage JavaScript, checkout RPCs and admin tools.

### 3.5 Delivery quote

Delivery pricing is area-based. The selected, canonical delivery area determines the configured delivery fee; the fee is not calculated from GPS distance, straight-line distance, road distance or ETA. Distance and routing may be used for serviceability guardrails and dispatch/ETA, but they must not silently change the delivery charge.

The authoritative delivery fee is read from the server-controlled fee configuration for the resolved area. The browser may display the returned quote but must never submit or determine the authoritative fee. Area aliases may help resolve customer input to a canonical area, but a free-text label alone is not a pricing authority. If an area has no active configured fee, checkout must fail closed with a clear unavailable-quote result rather than inventing or estimating a fee.

Separate three things:
- Food subtotal (catalogue/order domain).
- Delivery fee (configured fee for the selected canonical delivery area).
- Fixed platform service fee (existing R10 rule).

The server creates a quote with a version/expiry and recalculates the final amount atomically during order placement. Never trust a client-supplied fee or total. Preserve existing configured area fee amounts, including explicitly configured zero-fee areas, unless an authorised business decision changes them. The new quote-composition module accepts a canonical area ID and server-resolved fee in integer cents; it intentionally has no distance or ETA input.

A routing engine is for road distance and ETA, not for calculating the delivery fee or proving serviceability. Route-provider failure must not alter the configured area fee. A point must first fall inside an approved service zone and the store must be approved to serve that zone.

### 3.6 Immutable order destination

At order placement, persist a destination snapshot tied one-to-one to the order. It must capture the recipient/contact and the address text, locality, country and exact latitude/longitude accepted at checkout, plus delivery instructions and the selected zone/coverage policy version.

The order snapshot must not change when the customer later edits or deletes a saved address. Guest checkout must use an unguessable access capability and must not require a registered user. Access to guest destinations must be scoped to the guest order capability; never expose customer address data in public store listings or broad driver workspaces.

### 3.7 Driver presence and dispatch

Keep driver account/approval/availability separate from live location.

- A driver explicitly opts into being available.
- While on duty, the driver app sends timestamped, accuracy-aware GPS updates with a defined retention policy.
- Store current position separately from append-only/short-retention location history if history is needed for dispute or safety operations.
- Reject stale, implausibly inaccurate or out-of-order updates.
- Do not track a driver while offline or without the required permission.
- Dispatch matches only eligible drivers to paid/accepted/ready orders according to the existing order lifecycle and assignment concurrency controls.
- Initial dispatch can be an explicit nearby-driver offer/acceptance flow. Automatic ranking by ETA, batching and route optimisation are later capabilities.
- Driver navigation uses the order's immutable destination snapshot, not the customer's current profile address.

Driver location is sensitive operational data: restrict reads to the driver, assigned delivery workflow and narrowly authorised operations; do not expose raw coordinates to customers or other drivers.

## 4. API / domain boundaries

Suggested modules and use cases:

- `locations`: address validation, coordinate parsing, geocoding adapter, saved addresses, guest destinations.
- `serviceability`: zone lookup, point-in-polygon, store coverage, policy evaluation.
- `delivery-pricing`: quote composition and quote expiry/versioning.
- `orders`: immutable destination snapshot and atomic order placement.
- `dispatch`: driver presence, candidate selection, offers, assignment and status.
- `routing`: provider adapter for route distance/ETA; provider secrets stay server-side.

The browser calls application services/RPCs and renders results. It must not query private driver positions, write authoritative delivery fees or implement a second serviceability algorithm.

## 5. Migration and rollout strategy

Do not replace the existing model in one destructive migration. Use an expand/migrate/verify/switch/contract rollout:

1. Reconcile the canonical live schema dump and all historical SQL files. The live project has no recorded migration ledger, so filename order is not evidence of application order.
2. Establish a disposable/staging database from the reconciled baseline. The current Supabase development-branch mechanism applies recorded migrations; because production has no migration history, a branch created now would not be a trustworthy copy.
3. Confirm PostGIS availability/version and test extension installation, spatial types, GiST indexes, point-in-polygon, geography distance and query plans in staging.
4. Add new location/zone/snapshot structures without removing legacy columns or RPCs.
5. Do not backfill or trust legacy test coordinates. Preserve customer-entered address text where appropriate, but require customers to confirm or re-pin their real destination in the new flow. Do not fabricate coordinates from locality names or old centre pins.
6. Implement and test a single server-side serviceability and quote contract. Keep old RPCs as compatibility wrappers during transition where safe.
7. Migrate customer storefront, customer account, merchant location settings, admin zone management, checkout, order tracking and driver dispatch in separate vertical slices.
8. Shadow-compare old and new serviceability decisions against test fixtures and real, approved test addresses. Investigate every mismatch.
9. Switch reads/writes behind a controlled feature flag; monitor no-service, quote and order-placement errors.
10. Remove legacy area-string/centroid logic only after no callers remain and all order, refund, driver and admin journeys pass.

No production DDL, extension installation, data backfill or destructive change is part of this design document.

## 6. Required test matrix

- Address text only, precise pin, GPS permission granted/denied, map drag, manual decimal coordinates and South African coordinate formats.
- Invalid, swapped, out-of-range and incomplete coordinates.
- Point on polygon edge, just inside, just outside, overlapping zones and inactive zones.
- Store not approved for zone, admin suspension, owner suspension, admin restoration and exclusion.
- Store missing coordinates; destination missing coordinates; store radius cap.
- Multiple stores serving the same point; same store with multiple zones.
- Quote fee changes between quote and checkout; expired quote; routing-provider timeout.
- Guest checkout, registered customer, multiple saved addresses, address edited after order, address deleted after order.
- Duplicate/retried order placement and concurrent driver acceptance.
- Driver offline/available, stale GPS, inaccurate GPS, location permission revoked, reassignment and completed delivery.
- RLS/authorization tests for customer, guest, merchant, driver and admin roles.

## 7. Decisions deliberately not made yet

- Geocoding/map provider (Google Maps, Mapbox, HERE, or an OpenStreetMap-based provider): select only after checking coverage in the actual launch towns, pricing, South African address quality, API terms and key restrictions.
- Routing provider: choose based on rural road-network coverage, motorcycle/car routing profile, ETA quality, usage pricing and operational fallback.
- Exact zone geometry source: requires reviewed boundaries, not guessed centroids.
- Whether store fees are fixed by zone or tiered by routed distance: preserve current fees first, then evaluate actual operating costs.
- Driver location retention interval and automatic-dispatch policy: define with privacy, battery, network and safety requirements.

## 8. Acceptance criteria

The location rebuild is complete only when a customer can provide a precise destination, the platform can consistently identify which stores can serve that exact point, checkout produces a server-validated quote, the order retains an immutable destination, and an eligible driver can receive and fulfil that order without relying on free-text area matching.

All existing financial, role-separation, store approval, service-area approval, delivery PIN and cancellation invariants remain covered by automated tests.
