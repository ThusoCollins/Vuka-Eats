# Local Market — independent marketplace MVP

This is an original, responsive front-end prototype for a local multi-category delivery marketplace. The name and visual identity are placeholders and should be replaced after brand selection.

## Included in this prototype
- Responsive customer storefront
- Multi-category browsing
- Store and product search
- Sample local merchants and product catalogue
- Add-to-cart and quantity controls
- Basket subtotal calculation
- Delivery-area label editable in the browser
- Merchant onboarding/portal placeholders

## Not yet implemented
This is a front-end prototype, not a production ordering system. It has no backend, persistent database, authentication, merchant accounts, driver portal, admin portal, real inventory, live delivery tracking, payment processing, tax/invoice logic, or production security. Checkout is deliberately disabled beyond a demo information message.

## Run locally
Open `index.html` in a modern browser. For development, serve this directory with any static HTTP server.

## Proposed production architecture
- Front end: Next.js + TypeScript
- Backend: NestJS REST API
- Database: PostgreSQL
- Authentication: Supabase Auth or equivalent managed identity provider
- File storage: S3-compatible object storage
- Real-time events: WebSockets / managed realtime service
- Maps: provider selected after service-area and cost review
- Payments: South African payment gateway selected after merchant settlement requirements are confirmed

## Key business rules to implement server-side
1. A cart/order belongs to one merchant per order in MVP. Multi-merchant checkout should be a later feature because it creates split fulfilment and settlement complexity.
2. Product price and availability must be revalidated by the server at checkout.
3. Order totals, delivery fees, commissions and payouts must be calculated server-side, never trusted from browser values.
4. Order status changes must be validated against an explicit state machine and recorded in an immutable event/audit log.
5. A driver may only see deliveries assigned to that driver; merchants may only manage their own stores and orders.
6. Payment webhooks must be signature-verified and idempotent.
7. Location tracking should be collected only while needed for an active delivery and with appropriate notice and access controls.
8. Pharmacy and other regulated categories require additional merchant, product and regulatory checks before being enabled.

## Next engineering milestone
Build the backend schema, authentication and role-based access control, then connect customer checkout and merchant order acceptance. Confirm the launch town/service boundary and delivery operating model before enabling live delivery pricing or dispatch.


## Visual identity update
The prototype now uses a forest green, warm ivory, burnt orange and charcoal palette. Visual category, store and product markers use text labels rather than emoji.


## Merchant dashboard prototype
Open `merchant.html` to explore the merchant workspace: overview, sample order management, product catalogue (add/edit/pause/delete), store profile and merchant application draft. Demo data is stored in the current browser only. It does not create real accounts, submit applications, receive real orders or process payments. Do not enter sensitive identity or banking information.

The marketplace remains a static prototype. Production use requires a backend, authentication, database access controls, server-side validation, payment integration and deployment.
