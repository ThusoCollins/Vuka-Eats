# Dash Express

Dash Express is a local food-delivery marketplace connecting customers with food vendors, merchants and delivery drivers.

## Application

The repository currently uses a static multi-page frontend with Supabase-backed authentication, data and workflow operations. The primary customer marketplace entry point is `index.html`. Merchant, driver, customer-account and administrative workflows are provided by their respective HTML pages.

## Development

Requirements:
- Node.js 22 or later for repository quality checks.
- pnpm only where the existing Vite development toolchain is required.

Run repository checks:

```sh
npm run check
```

Run the existing Vite development server:

```sh
pnpm install --frozen-lockfile
pnpm dev
```

Build with Vite:

```sh
pnpm build
```

The Vite build and the GitHub Pages publishing mechanism must be treated as separate until the deployment workflow is deliberately standardised. Do not assume that a successful static-site deployment validates the Supabase-backed application.

## Engineering documentation

- [Architecture and boundaries](docs/architecture.md)
- [Quality, release and load-testing policy](docs/quality-and-release.md)
- [Database migration policy](docs/database-migrations.md)

## Security and production readiness

Never commit service-role keys, database passwords, access tokens or other secrets. Browser-side Supabase credentials must be limited to the intended public key and protected by correctly configured Row Level Security and database grants.

Automated repository checks do not replace production database verification, role/permission review, end-to-end workflow testing or load testing.
