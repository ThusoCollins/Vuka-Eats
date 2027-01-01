# Dash Express

Dash Express is a local food-delivery marketplace connecting customers with food vendors, merchants and delivery drivers.

## Application

The repository uses a static multi-page frontend with Supabase-backed authentication, data and workflow operations. The primary customer marketplace entry point is `index.html`. Merchant, driver, customer-account and administrative workflows are provided by their respective HTML pages. Customer account, order tracking, driver, merchant dashboard/onboarding and financial administration controllers now live in domain modules under `src/modules/`, with tested data-access services and unchanged public page URLs. Other administrative review pages remain on their existing controllers during the gradual transition.

## Development

Requirements:
- Node.js 22 or later.
- pnpm 10.8.1 or a compatible pnpm 10 release.

Install the locked dependencies:

```sh
pnpm install --frozen-lockfile
```

Run the repository checks and unit tests:

```sh
pnpm check
pnpm test:unit
```

Run the Vite development server:

```sh
pnpm dev
```

Build and verify all application pages:

```sh
pnpm build
pnpm check:build
```

The Vite build and the GitHub Pages publishing mechanism must be treated as separate until the deployment workflow is deliberately standardised. Do not assume that a successful static-site deployment validates the Supabase-backed application.

## Engineering documentation

- [Application inventory and migration sequence](docs/application-inventory.md)
- [Architecture and boundaries](docs/architecture.md)
- [Quality, release and load-testing policy](docs/quality-and-release.md)
- [Database migration policy](docs/database-migrations.md)

## Security and production readiness

Never commit service-role keys, database passwords, access tokens or other secrets. Browser-side Supabase credentials must be limited to the intended public key and protected by correctly configured Row Level Security and database grants.

Automated repository checks do not replace production database verification, role/permission review, end-to-end workflow testing or load testing.
