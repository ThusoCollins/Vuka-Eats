# Database migration policy

The repository currently contains SQL files at its root, including an initial schema file and numerous feature migrations. Their filenames do not establish a safe execution order or prove which migrations are installed in production.

## Rules

1. Never delete a migration because it appears old or redundant.
2. Never replay a migration against production without first checking whether it has already been applied and whether it is safe to run more than once.
3. Record each migration's purpose, dependencies, application date/environment and verification result.
4. New migrations must have a unique ordered version, a descriptive name and a reviewable SQL diff.
5. Prefer forward fixes over editing a migration that may already have run in a shared environment.
6. Test migrations against a disposable/staging database before production.
7. Back up production before material schema or data changes.
8. Review RLS policies, grants, triggers and RPC permissions as part of every relevant migration.

## Migration directory transition

The existing root-level SQL files are intentionally not moved in this cleanup. First reconcile them with the actual Supabase migration history and production schema. Once that inventory is complete, move or baseline them in a controlled change without changing SQL contents or pretending that historical files are newly applied migrations.
