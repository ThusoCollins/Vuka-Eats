# Dash Express application inventory

## Why this document exists

This is the baseline for the gradual architecture migration. It records the current entry points and responsibilities so that files can be moved without losing working behaviour or changing public URLs accidentally.

## Current application shape

Dash Express is a static multi-page web application. Each HTML file is a public entry point, its page-specific JavaScript coordinates the user interface, and the shared browser Supabase client connects to the Supabase backend. The application is not currently a React single-page application.

The Vite build now treats every root-level HTML page as a separate entry point. Existing classic browser scripts are deliberately preserved rather than being converted to ES modules in the same change. The build copies only root-level frontend assets; SQL migrations and engineering documentation are not part of the frontend output.

### Customer-facing pages

| Entry point | Current controller | Responsibility |
| --- | --- | --- |
| `index.html` | `app.js` | Marketplace discovery, delivery-area selection, basket and checkout |
| `customer-account.html` | `customer-account.js` | Customer authentication, profile, order history and updates |
| `track-order.html` | `track-order.js` | Guest order tracking, delivery PIN display and eligible cancellation requests |

### Merchant pages

| Entry point | Current controller | Responsibility |
| --- | --- | --- |
| `merchant.html` | `merchant.js` | Merchant authentication, store switching, menu, orders, store details, delivery areas and notifications |
| `merchant-register.html` | `merchant-onboarding.js` | Merchant account access and store application submission |

### Driver pages

| Entry point | Current controller | Responsibility |
| --- | --- | --- |
| `driver.html` | `driver.js` | Driver authentication, availability, delivery queue, active deliveries and earnings |
| `driver-register.html` | Inline page script | Driver registration and account eligibility |

### Administrator pages

| Entry point | Current controller | Responsibility |
| --- | --- | --- |
| `financial-dashboard.html` | `financial-dashboard.js` | Financial settings, EFT verification, refunds, settlement and staff-account controls |
| `merchant-review.html` | `merchant-review.js` | Merchant application review and related operational review tools |
| `driver-review.html` | `driver-review.js` | Driver application review |
| `store-review.html` | `store-review.js` | Store and menu verification |
| `delivery-fees.html` | `delivery-fees.js` | Delivery-area catalogue, map centres and delivery fees |

These are the current public page paths. They must remain stable during internal refactoring unless a separately reviewed redirect is introduced.

## Current shared and backend boundaries

- `supabase-client.js` creates the browser Supabase client and exposes `window.vukaSupabase`. It also exposes a shared administrator-access helper.
- Page controllers call Supabase tables and RPC functions directly. This is the main coupling to reduce during modularisation.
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
2. Centralise Supabase client creation and typed/configured access without changing the existing browser contract prematurely.
3. Extract shared, side-effect-free utilities and validation.
4. Introduce domain service modules for marketplace, customer, merchant, driver, administration, orders and delivery. Move one call path at a time.
5. Move page controllers behind the existing HTML entry points; preserve route names and DOM contracts during the transition.
6. Move static assets into `public/assets` with all paths updated and verified.
7. Extract inline page scripts into page-specific source modules.
8. Add unit, integration and end-to-end coverage for critical user journeys.
9. Reconcile Supabase migration history, then adopt a versioned migration directory without replaying historical SQL.
10. Remove obsolete dependencies and files only after reference and build checks prove they are unused.

## Non-goals

- No visual redesign as part of structural migration.
- No replacement of existing business rules with newly invented behaviour.
- No database migration or production Supabase operation as part of a frontend file move.
- No change to public URLs without an explicit compatibility plan.
- No framework rewrite solely to make the repository look modern.
