# Live Supabase catalog inventory — 2027-01-01

**Project:** Vuka Eats (`agcsxakvhsxwftrmemyz`)  
**Database:** PostgreSQL 17.12, EU West (Ireland)  
**Method:** Direct, read-only catalog queries through the connected Supabase project  
**Data handling:** No application row values were exported. Queries were limited to schema metadata, object definitions, ACLs, storage configuration and advisor output.  
**Status:** Catalog-derived inventory; **not** a canonical `pg_dump` archive.

## Verified object counts

| Object | Count |
|---|---:|
| Public tables | 38 |
| Public indexes | 91 |
| Public constraints | 204 |
| Public RLS policies | 67 |
| Non-internal public triggers | 14 |
| Public functions/procedures | 76 |
| Public sequences | 1 |
| Public enum types | 3 |

RLS is enabled on all 38 public tables. The three public enums are `account_role`, `order_status` and `payment_status`. The order-number sequence is `public.orders_order_number_seq`, owned by `postgres`, starts at 1, increments by 1, has cache 1 and does not cycle.

The inventory also queried table columns and defaults, constraints, index definitions, policy expressions, function definitions and settings, trigger definitions, object owners and ACLs, default privileges, and extension metadata.

## Extensions

The inspected project reports:

- `pgcrypto` 1.3 in `extensions`
- `uuid-ossp` 1.1 in `extensions`
- `pg_stat_statements` 1.11 in `extensions`
- `supabase_vault` 0.3.2 in `vault`
- `plpgsql` 1.0 in `pg_catalog`

PostGIS was not installed in the prior extension inspection.

## Storage configuration and policies

Two application buckets were confirmed:

| Bucket | Public | Maximum file size | Allowed MIME types |
|---|---|---:|---|
| `driver-documents` | No | 10 MiB | PDF, JPEG, PNG |
| `merchant-product-images` | Yes | 5 MiB | JPEG, PNG, WebP |

Six policies were found on `storage.objects`:

- Authenticated applicants and administrators can read driver documents subject to ownership/admin checks.
- Authenticated applicants can upload their own driver documents while their application is pending.
- Merchant owners can insert, update and delete product images when the object path identifies their user and a store they own.
- Product images are publicly readable.

These policies are part of the application security surface and must be preserved in any staging baseline. The default Supabase schema dump may omit managed schemas; storage policy/configuration must therefore be separately captured and reconciled.

## Default privileges and existing object ACLs

The live `pg_default_acl` query returned these relevant defaults:

- Objects created by `supabase_admin` in `public`: broad table privileges for `anon`, `authenticated` and `service_role`; sequence privileges and function EXECUTE for those roles.
- Objects created by `postgres` in `public`: table defaults grant `TRUNCATE`, `REFERENCES` and `TRIGGER` to `anon`, `authenticated` and `service_role`; sequences and functions default to `postgres`.
- Objects created by `postgres` in `storage`: broad table, sequence and function defaults are granted to `anon`, `authenticated` and `service_role`.

Existing object ACLs are not identical to these defaults. The catalog query specifically confirmed extra table-level privileges on `public.merchant_applications` and `public.platform_financial_settings`. RLS does not neutralise every table-level privilege. Do not issue blanket revokes or change default privileges until the intended migration creator role, staging behaviour and managed-schema dependencies have been verified.

## Staging and migration state

- The Supabase migration listing is empty.
- No development branches currently exist for this project.
- A branch created from the empty migration ledger will not reproduce the live schema and will not carry production data.
- No branch or separate staging project was created. Any paid infrastructure must be costed and explicitly approved first.

## What this inventory does not prove

This work is an extensive catalog extraction, but it is not a byte-for-byte or restore-tested `pg_dump`. It does not, by itself, prove that every managed-schema object, role attribute, database-level setting, publication, subscription, extension-owned object, or platform configuration has been captured. Nor does it provide a supported migration history.

Before declaring a faithful baseline, compare this catalog inventory with a canonical schema-only dump or complete supported restore/export procedure. In particular, validate object ownership and grants, managed-schema policies/triggers, auth/storage configuration, and extension setup in a disposable staging environment.

## Next steps

1. Finish reconciling this catalog inventory with all historical SQL files and generated TypeScript types.
2. Obtain a complete schema-only export if the available connected tools cannot produce a restore-tested equivalent.
3. Establish staging from a reviewed baseline rather than from the empty migration ledger.
4. Validate the baseline and existing workflows before writing the distance quote persistence migration.
5. Keep all live changes read-only until a migration is reviewed and staging tests pass.
