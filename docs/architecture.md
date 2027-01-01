# Dash Express architecture

## Current architecture

Dash Express is a static multi-page web application. Customer, merchant, driver and administrative pages are separate HTML entry points. Browser-side JavaScript provides page behaviour and calls Supabase through the shared client configuration. Supabase is responsible for authentication, persistent data, database functions and access control.

The repository is being migrated progressively. The customer-account, order-tracking, driver, merchant and financial-administration controllers now live under their respective domain directories in `src/modules/`. Merchant and financial-administration data access is centralised in tested domain services. Their existing HTML entry points are preserved. Other administrative review controllers remain in their existing locations until their dependencies and runtime behaviour can be migrated safely.

## Architectural boundaries

- **Presentation:** HTML and CSS render the experience. Presentation code must not become the authority for permissions, prices, delivery eligibility, order state or financial calculations.
- **Application layer:** page controllers coordinate user actions and call application services. Keep page-specific behaviour out of unrelated portals.
- **Service/data layer:** domain services own Supabase queries and RPC invocation. They should preserve existing RPC contracts and centralise error propagation and response mapping without duplicating database business rules.
- **Database:** PostgreSQL constraints, functions and Row Level Security enforce business invariants. Never rely on hiding a button or a browser-side check as an authorisation boundary.
- **External integrations:** payment providers, messaging and maps must be isolated behind explicit service interfaces so they can be replaced without rewriting order workflows.

## Role and domain boundaries

Customer, merchant, driver and administrator are separate security principals. A user must not obtain another role's permissions by changing browser state or calling a page directly. Every privileged RPC must validate the authenticated identity and role server-side.

Order, payment, refund, delivery, store availability and payout state transitions must be explicit and auditable. Financial values must be calculated by trusted server-side logic and recorded consistently.

## Change-management rules

1. Preserve existing public page URLs unless a redirect is deliberately implemented and tested.
2. Make small, reversible changes; avoid combining a visual redesign with a data or security change.
3. Do not delete SQL migration history. Establish applied migration state before changing migration layout.
4. Add or update tests for every material workflow change.
5. Keep secrets out of browser code and Git. Browser-visible Supabase anon/publishable keys are only acceptable with correctly configured RLS and restricted RPC grants.
6. Document schema changes, environment requirements, operational recovery and release steps.
7. Prefer progressive modularisation over a one-shot framework rewrite.

## Current limitations

Most page controllers still mix DOM rendering, user interaction and workflow coordination. The customer account, order-tracking, driver, merchant and financial-administration pages now delegate their Supabase data access to domain services; the remaining administrative review pages still need the same separation. SQL files remain at the repository root until their actual production application history is reconciled.
