# Dash Express marketplace operating rules

**Status:** Recommended operating baseline for implementation; commercial values and provider integrations remain configuration decisions.
**Date:** 2027-01-01
**Scope:** Customer ordering, merchant operations, delivery pricing, driver dispatch, payments, settlements, refunds and platform controls.

This document replaces informal or hard-coded business rules where they conflict with the operating model below. These are established delivery-marketplace design patterns, not claims that every platform uses identical policies. Exact prices, commissions, timeouts, payment methods and contractual terms must be configured and tested before launch.

## 1. Marketplace model and authority

- Dash Express is a multi-merchant food-delivery marketplace. A customer places an order with one restaurant/store per order. Multi-store carts are not supported unless a later product decision introduces split orders and separate fulfilment.
- The platform owns the customer order journey, payment orchestration, delivery quote, dispatch workflow, customer support and financial ledger.
- Merchants own their menus, item availability, preparation estimates and acceptance/preparation workflow, subject to platform policy.
- Drivers fulfil delivery tasks offered or assigned by the platform. Driver compensation is a separate payable calculated under a configured driver-compensation schedule; it is not automatically equal to the customer delivery fee.
- Merchant, driver and customer capabilities are distinct. A person may hold multiple roles only through explicit, separately authorised role membership; a merchant session must never inherit driver permissions, or vice versa.
- Do not impose arbitrary business limits (such as a fixed number of stores per owner) in application code. Any risk, onboarding or account limit must be an explicit, configurable policy with an admin audit trail.

## 2. Store onboarding and marketplace visibility

- A merchant application must pass identity/business and payout-detail checks appropriate to the market before the merchant can transact.
- A store is not orderable until required profile, menu, operating hours, service coverage, payment/settlement details and compliance checks are approved.
- Customers may discover published stores without first entering a delivery address. A store may be visible while marked unavailable for the customer's current destination.
- Store availability is contextual: published status, operating hours, temporary pause, item availability, capacity and destination serviceability all matter.
- Merchants can pause orders and mark individual items unavailable. The server must re-check status at checkout and order placement.
- Store owners can request service coverage changes; platform operations approve, restrict or suspend coverage. All administrative changes require actor, reason and timestamp.

## 3. Customer address and serviceability

- Customers may save multiple addresses and select one per order. Guest checkout may be supported using a secure, unguessable order-access mechanism.
- A delivery destination must be a sufficiently precise, customer-confirmed address/pin. Do not infer a home address from a town name, area centroid, device IP or legacy test coordinates.
- Serviceability is determined server-side from the exact destination, approved store coverage and operational constraints. A delivery zone is a coverage boundary, not a delivery-price bucket.
- A store can serve only active, approved coverage. A suspended zone or store coverage relationship blocks new orders immediately.
- A route must be available and within configured operational limits before a distance-priced delivery quote can be issued. Straight-line distance may be diagnostic only; it is not a substitute for road distance.
- The same serviceability decision must be used by checkout and final order creation. Never trust browser-only checks.

## 4. Distance-based delivery pricing

- Delivery price is calculated from the routed road distance between the store pickup point and the customer's confirmed delivery point.
- Use a server-side routing provider adapter. Keep provider credentials server-side and persist the provider, route distance, quote timestamp and pricing-policy version used.
- Use a configurable formula, initially: delivery fee = base fee + (billable route km × per-km rate). Support configurable minimum and maximum fees, distance rounding/billing increments and optional market/store-specific overrides. Do not hard-code monetary rates in the browser or source code.
- The quote must clearly disclose the delivery fee before payment. Do not silently add surge, weather, demand or remote-area multipliers. If such pricing is introduced, it must be an explicit, versioned and disclosed policy.
- A route-provider timeout, invalid route or missing destination must not silently fall back to straight-line distance or an old area fee. Return a retryable quote-unavailable result and do not accept payment until a valid quote can be produced.
- A delivery quote is server-generated, short-lived and bound to store, destination, basket context and pricing-policy version. Recalculate/validate it atomically at order placement. If it changed, show the revised total and obtain customer confirmation before charging.
- Delivery fee, merchant food subtotal, taxes (where applicable), optional platform/service fees, discounts and tips are separate line items. No fee may be hidden inside another line item.
- Do not preserve a fixed service fee or legacy area fee merely because it existed previously. Any platform fee must be an explicit, configurable commercial decision and shown before checkout.

## 5. Basket, checkout and order creation

- Validate store is orderable, menu items remain active, quantities/options are valid, stock/capacity is available, minimum basket requirements are met (if configured), destination is serviceable, route quote is valid and payment method is supported.
- The server calculates every amount. Client totals, delivery fees, discounts, commissions and payout values are untrusted inputs.
- Create the order, immutable destination snapshot, quote snapshot, payment intent/reference and financial ledger entries transactionally or through an idempotent orchestration that can safely recover from partial provider failure.
- Store the item names, option selections, quantities and prices as an order-time snapshot. Later menu edits must not rewrite historical orders.
- Prevent duplicate order/payment creation with idempotency keys and unique provider references.
- The destination snapshot must remain unchanged if the customer later edits a saved address.

## 6. Order state machine

Use explicit, validated transitions. A suggested lifecycle is:

1. awaiting_payment (where payment is required before submission).
2. payment_pending / payment_verification_required for asynchronous payment methods.
3. placed once payment is confirmed or an authorised payment policy permits merchant acceptance.
4. accepted or rejected by the merchant.
5. preparing.
6. ready_for_pickup.
7. driver_assigned.
8. picked_up / in_transit.
9. delivered.
10. Terminal alternatives: cancelled, failed, refunded (with refund status tracked independently where partial or asynchronous).

The implementation may use fewer persisted states if equivalent events and invariants are represented. Every transition must validate actor, current state, timestamp and allowed next state. Keep an append-only order event/audit history. Do not let a client directly write arbitrary status values.

## 7. Merchant acceptance and preparation

- Merchants receive orders only when their store is orderable.
- Merchant acceptance/rejection has a configurable response deadline. If the merchant does not respond, the platform expires the offer, informs the customer and initiates the appropriate payment void/refund workflow. Do not leave orders indefinitely pending.
- Rejection requires a reason code; free-text detail may supplement it.
- Merchants update preparation status and a realistic ready estimate. The platform records late preparation and can adjust dispatch timing.
- Merchants cannot mark an order delivered or verify the customer's delivery PIN.

## 8. Payment, cancellation and refunds

- Support payment methods through explicit provider adapters and a payment state machine. A payment is not successful merely because the customer uploaded proof or entered a reference; asynchronous EFT requires verified settlement or an approved bank/provider confirmation process.
- Do not require a particular payment method in domain logic. Enable only methods with reliable confirmation, reconciliation, refund and dispute handling.
- Do not dispatch unpaid or unverified orders unless a specifically authorised credit/cash policy exists.
- Cancellation eligibility depends on order state, payment state and who initiated it—not an arbitrary elapsed-time rule alone.
- Before merchant acceptance/preparation, customer cancellation can generally be allowed and payment voided/refunded according to provider state.
- After preparation starts or a driver is assigned, cancellation must use a disclosed policy and may require merchant/operations review. Record item-level and delivery-level fulfilment so refunds are fair and auditable.
- Merchant rejection, merchant timeout, unavailable items, failed delivery and platform cancellation must each have explicit refund outcomes.
- Refunds may be full or partial. Refund the amounts actually charged for the affected components; do not hard-code a universal formula that assumes the delivery service was or was not performed.
- Refund requests, approvals, provider submissions and confirmed settlements are separate events. Never mark a refund complete until the provider/bank confirms it.
- Keep a double-entry or equivalently reconcilable financial ledger. Never change historical order totals to represent a refund.

## 9. Driver eligibility, dispatch and compensation

- Only approved, active drivers who explicitly mark themselves available may receive offers.
- Driver location is collected only while the driver is on duty and has granted location permission. Store timestamp and accuracy; reject stale or implausible updates and stop tracking when offline.
- Dispatch considers driver eligibility, current workload, pickup proximity/ETA, delivery constraints and fairness. Begin with one active assignment per driver unless batching is deliberately implemented and tested.
- Offers expire after a configurable window. Drivers may accept or decline; timeout/decline returns the order to the eligible pool. Use atomic assignment to prevent two drivers claiming one order.
- Driver compensation is configured independently from the customer delivery fee. It may consider completed route distance, base pay, waiting time, incentives and adjustments, subject to the driver agreement. The customer fee is platform revenue and/or delivery-cost recovery; it is not automatically passed through to the driver.
- Driver earnings become payable only when the delivery is validly completed, with dispute/adjustment controls and a traceable ledger.
- Delivery completion requires proof appropriate to the risk level (for example a one-time customer PIN). Store only a secure hash for verification; do not retain a reusable plaintext delivery PIN. Limit attempts, bind verification to the assigned driver/order, and make completion atomic and idempotent.
- Customer tracking exposes delivery progress and an appropriate ETA, not raw driver GPS history or sensitive driver data.

## 10. Merchant settlement and platform revenue

- Maintain separate ledgers for customer charges, merchant proceeds, platform commission/fees, delivery costs, driver earnings, refunds, chargebacks and adjustments.
- Merchant settlement is calculated from captured customer funds, completed/eligible orders, configured commission, discounts funding responsibility, refunds and authorised adjustments.
- Commission rates and payout schedules are configurable and disclosed in merchant terms. Do not hard-code a universal commission or assume all merchants pay the same rate.
- Payouts use reconciled ledger balances and verified merchant payout details. Support payout batches, status tracking, failures, reversals and downloadable statements.
- Never calculate merchant payout by subtracting only one visible fee from the basket total; use the complete ledger and funding responsibility for each promotion/refund.

## 11. Customer support, disputes and trust

- Provide order-specific support for missing/wrong items, late delivery, failed delivery, payment issues and refund disputes.
- Capture evidence and event history with role-restricted access. Give each case a status, owner, reason and resolution.
- Ratings/reviews should be limited to genuine completed orders and protected against duplicate or abusive submissions.
- Fraud controls should include rate limits, payment idempotency, suspicious account/order review, delivery PIN attempt limits and auditable admin overrides.

## 12. Security, privacy and operations

- Enforce authorization and critical invariants in PostgreSQL/RPC/Edge Functions, not only in frontend code.
- Apply least-privilege RLS to customer addresses, orders, driver location, payment data and financial ledgers. Never expose service-role credentials to browsers.
- Keep personal and location data only as long as operational, legal and dispute requirements justify; define retention and deletion policies.
- Record privileged actions with actor, reason and before/after values. Admin overrides must not silently rewrite financial or order history.
- Use observability for payment failures, quote failures, order timeouts, dispatch failures, refunds, payout reconciliation and suspicious activity.
- All critical commands must be transactional or idempotent, with retry-safe external-provider workflows and reconciliation jobs.

## 13. Configuration decisions required before launch

Do not invent these values in code. They must be approved, configured and tested:
- Routing/geocoding provider and market coverage.
- Base delivery fee, per-kilometre rate, minimum/maximum fee, rounding increments and any disclosed surcharges.
- Store coverage polygons and operational distance limits.
- Payment methods and confirmation/refund capabilities.
- Merchant response deadline and preparation/dispatch timing.
- Merchant commission, promotional funding rules and payout schedule.
- Driver compensation schedule, engagement model and payout schedule.
- Cancellation/refund matrix by order/payment/fulfilment state.
- Any platform/service fee, tax presentation and tip policy.
- Data retention, customer support and dispute SLAs.

## 14. Implementation and migration guardrails

- Treat legacy area fees, fixed service fees, arbitrary owner store caps, old cancellation windows and plaintext PIN behaviour as untrusted legacy policy until each has been reviewed and replaced. Existing shop and area coordinates may be used as explicitly approved development/test fixtures for routing, distance and serviceability tests; they are not verified production locations and must never be used to seed production coverage or customer destinations.
- Existing coordinates are test data. They may be used in isolated development/test fixtures with explicit approval, but must not seed production zones, addresses or live serviceability decisions.
- Reconcile the live Supabase schema and SQL history before writing executable migrations. Build and test migrations against a trustworthy staging baseline. No production DDL, destructive migration, provider charge or deployment is implied by this policy document.
- Implement vertical slices with automated tests for role isolation, quote calculation, quote expiry, order state transitions, idempotency, payment reconciliation, refunds, dispatch races, delivery proof and settlement arithmetic.
- Keep the current customer-facing visual identity unless a separate UX change is approved. Business-rule changes must not be used as justification for unrelated visual redesign.
