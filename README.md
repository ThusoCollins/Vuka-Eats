# Dash Express

Dash Express is a local food-delivery marketplace connecting customers with food vendors, merchants and delivery drivers.

## Application

The repository uses a static multi-page frontend with Supabase-backed authentication, data and workflow operations. The primary customer marketplace entry point is `index.html`. Merchant, driver, customer-account and administrative workflows are provided by their respective HTML pages. Customer, merchant, driver and all administrator page controllers now live in domain modules under `src/modules/`, with tested data-access services and unchanged public page URLs. Financial operations, application reviews, store verification and delivery-area administration use dedicated domain services.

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

Run the local Supabase stack first, then configure the browser client:

```sh
supabase start
supabase status
```

Copy `.env.example` to `.env.local` and set the local API URL and local anon/publishable key printed by Supabase. The development server intentionally refuses to start without these local values; it will not silently connect to production.

Then run the Vite development server:

```sh
pnpm dev
```

The local database is not yet a faithful production schema copy. See [Supabase local development and migration safety](supabase/README.md) before testing database-backed workflows. A normal production build uses the existing hosted project configuration unless explicit build environment values override it; do not use `pnpm preview` for local database testing.

Build and verify all application pages:

```sh
pnpm build
pnpm check:build
```

## GitHub Pages deployment

The production build uses the `/Vuka-Eats/` base path required by the project-site URL. The `Deploy Dash Express to GitHub Pages` workflow validates the repository, builds every HTML entry point, verifies the output, and publishes the `dist/` artifact when changes are pushed to `main`. It can also be started manually from the Actions tab.

In repository settings, **Settings → Pages → Build and deployment → Source** must be set to **GitHub Actions**. The workflow requires the repository's Pages feature to be enabled. The deployed site is available at:

`https://thusocollins.github.io/Vuka-Eats/`

A successful static-site deployment does not validate the Supabase-backed application, production database permissions, payment flows or external service configuration.

## Engineering documentation

- [Application inventory and migration sequence](docs/application-inventory.md)
- [Architecture and boundaries](docs/architecture.md)
- [Quality, release and load-testing policy](docs/quality-and-release.md)
- [Database migration policy](docs/database-migrations.md)

## Security and production readiness

Never commit service-role keys, database passwords, access tokens or other secrets. Browser-side Supabase credentials must be limited to the intended public key and protected by correctly configured Row Level Security and database grants.

Automated repository checks do not replace production database verification, role/permission review, end-to-end workflow testing or load testing.
