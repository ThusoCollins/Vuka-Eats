# Dash Express application inventory

## Why this document exists

This is the baseline for the gradual architecture migration. It records the current entry points and responsibilities so that files can be moved without losing working behaviour or changing public URLs accidentally.

## Current application shape

Dash Express is a static multi-page web application. Each HTML file is a public entry point, its page-specific JavaScript coordinates the user interface, and the shared browser Supabase client connects to the Supabase backend. The application is not currently a React single-page application.

The Vite build treats every root-level HTML page as a separate entry point. Existing classic browser scripts are preserved unless a page is deliberately migrated to an ES module. The build copies only root-level frontend assets; SQL migrations and engineering documentation are not part of the frontend output.

### Customer-facing pages

| Entry point | Current controller | Responsibility |
| --- | --- | --- |
| `index.html` | `app.js` | Marketplace discovery, delivery-area selection, basket and checkout |
| `customer-account.html` | `src/modules/customers/customer-account-page.js` | Customer authentication, profile, order history and updates |
| `track-order.html` | `src/modules/orders/order-tracking-page.js` | Guest order tracking, delivery PIN display and eligible cancellation requests |

### Merchant pages

| Entry point | Current controller | Responsibility |
| --- | --- | --- |
| `merchant.html` | `src/modules/merchants/merchant-page.js` | Merchant authentication, store switching, menu, orders, store details, delivery areas and notifications |
| `merchant-register.html` | `src/modules/merchants/merchant-onboarding-page.js` | Merchant account access and store application submission |

### Driver pages

| Entry point | Current controller | Responsibility |
| --- | --- | --- |
| `driver.html` | `src/modules/drivers/driver-page.js` | Driver authentication, availability, delivery queue, active deliveries and earnings |
| `driver-register.html` | Inline page script | Driver registration and account eligibility |

### Administrator pages

| Entry point | Current controller | Responsibility |
| --- | --- | --- |
| `financial-dashboard.html` | `src/modules/administration/financial-dashboard-page.js` | Financial settings, EFT verification, refunds, settlement and staff-account controls |
| `merchant-review.html` | `src/modules/administration/merchant-review-page.js` | Merchant application review and related operational review tools |
| `driver-review.html` | `src/modules/administration/driver-review-page.js` | Driver application review |
| `store-review.html` | `src/modules/administration/store-review-page.js` | Store and menu verification |
| `delivery-fees.html` | `src/modules/administration/delivery-fees-page.js` | Delivery-area catalogue, map centres and delivery fees |

These are the current public page paths. They must remain stable during internal refactoring unless a separately reviewed redirect is introduced.

## First customer-domain extraction

The first shared utility module is `src/shared/utilities/format.js`. It contains the existing HTML-escaping, rand-formatting and date-formatting helpers previously defined inside the customer-account controller.

Customer account data access is separated into `src/modules/customers/customer-account-service.js`. The customer-account controller calls that service for role verification, profile reads and writes, order history and notifications. Order tracking is separated into `src/modules/orders/order-tracking-service.js`, which owns the existing status-read and cancellation RPC calls. Driver data access is separated into `src/modules/drivers/driver-service.js`, which owns the existing driver workspace, availability, assignment, delivery-status, PIN-verification and account-role reads. Merchant dashboard and onboarding data access is separated into `src/modules/merchants/merchant-service.js`, covering account eligibility, approved merchant/store discovery, catalogue operations, store settings and location, delivery-area requests, notifications, order management, application status and store-limit checks. Financial administration data access is separated into `src/modules/administration/financial-admin-service.js`, covering financial ledger reads, earnings, EFT bank settings and verification, refunds, staff authentication, merchant settlements and driver payouts. Other administrator review operations are separated into `src/modules/administration/admin-operations-service.js`, covering merchant and driver application review, store verification, delivery-area approvals, radius configuration, exclusions, notifications and delivery-area fee/centre management. These services preserve the existing Supabase RPC names and parameter contracts; they do not replace database-side business rules.

The customer-account, order-tracking, driver, merchant dashboard, merchant onboarding and all five administrator controllers now live in their respective domain directories under `src/modules/`. Their existing HTML entry points and public URLs are unchanged. Node's built-in test runner covers shared helpers and the customer, order-tracking, driver, merchant, financial administration and administrator review service contracts under `tests/unit/`, without introducing a third-party test framework.

## Current shared and backend boundaries

- `supabase-client.js` creates the browser Supabase client and exposes `window.vukaSupabase`. It also exposes a shared administrator-access helper.
- The customer-account page is the first page whose RPC data access is routed through a domain service. Other page controllers still call Supabase tables and RPC functions directly.
- PostgreSQL functions, constraints, grants and Row Level Security are part of the security boundary. Frontend checks are not substitutes for backend authorisation.
- The Supabase Edge Function for staff account management is under `supabase/functions/manage-staff-auth/`.
- SQL schema and feature migrations are currently at the repository root. Their execution order and production-applied state must be reconciled before relocating them.
- The Edge Function folder currently contains both `index.ts` and `index.js`. Confirm the deployed entry point before removing either file.

## Target source organisation

The intended destination is domain-oriented, not one large folder per technology:

```text
public/
  assets/
    images/
    icons/
    fonts/

src/
  app/
    config/
    initialization/
    routing/
  modules/
    marketplace/
    customers/
    merchants/
    drivers/
    administration/
    orders/
    payments/
    delivery/
  integrations/
    supabase/
  shared/
    components/
    constants/
    utilities/
    validation/
    styles/

supabase/
  functions/
  migrations/

tests/
  unit/
  integration/
  e2e/

docs/
scripts/
.github/
```

This is a destination, not a requirement to create empty directories. A module is moved only when its dependencies, public references and behaviour can be verified.

## Migration sequence

1. Keep the existing pages working and establish static checks plus a multi-page build.
2. Extract shared, side-effect-free utilities and validation behind tests.
3. Centralise Supabase client creation and introduce domain data-access services while preserving the current browser contract during transition.
4. Introduce domain service modules for marketplace, customer, merchant, driver, administration, orders and delivery. Move one call path at a time.
5. Move page controllers behind the existing HTML entry points; preserve route names and DOM contracts during the transition.
6. Move static assets into `public/assets` with all paths updated and verified.
7. Extract inline page scripts into page-specific source modules.
8. Add integration and end-to-end coverage for critical user journeys.
9. Reconcile Supabase migration history, then adopt a versioned migration directory without replaying historical SQL.
10. Remove obsolete dependencies and files only after reference and build checks prove they are unused.

## Non-goals

- No visual redesign as part of structural migration.
- No replacement of existing business rules with newly invented behaviour.
- No database migration or production Supabase operation as part of a frontend file move.
- No change to public URLs without an explicit compatibility plan.
- No framework rewrite solely to make the repository look modern.
