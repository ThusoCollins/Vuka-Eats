#!/usr/bin/env bash
set -Eeuo pipefail

# Read-only schema export for the active Dash Express Supabase project.
# The connection string is read silently and is never written to the repository.

readonly EXPECTED_PROJECT_REF="agcsxakvhsxwftrmemyz"
readonly OUTPUT_DIR="supabase/audit/exports"

if ! command -v supabase >/dev/null 2>&1; then
  printf '%s\n' "Supabase CLI is required. Install CLI v3.4.0 or later, then retry." >&2
  exit 1
fi

if ! command -v node >/dev/null 2>&1; then
  printf '%s\n' "Node.js is required to validate the CLI version and database target." >&2
  exit 1
fi

cli_version="$(supabase --version)"
if ! node -e '
  const match = String(process.argv[1]).match(/(\d+)\.(\d+)\.(\d+)/);
  if (!match) process.exit(1);
  const [, major, minor] = match.map(Number);
  if (major < 3 || (major === 3 && minor < 4)) process.exit(1);
' "$cli_version"; then
  printf 'Supabase CLI %s is not supported. Use v3.4.0 or later.\n' "$cli_version" >&2
  exit 1
fi

if [[ -n "${DASH_EXPRESS_SCHEMA_DATABASE_URL:-}" ]]; then
  database_url="$DASH_EXPRESS_SCHEMA_DATABASE_URL"
else
  printf '%s' "Paste the direct PostgreSQL connection string for project ${EXPECTED_PROJECT_REF} (input hidden): "
  IFS= read -r -s database_url
  printf '\n'
fi

cleanup() {
  unset database_url DASH_EXPRESS_SCHEMA_DATABASE_URL
}
trap cleanup EXIT

if [[ -z "$database_url" ]]; then
  printf '%s\n' "No database connection string supplied; nothing was exported." >&2
  exit 1
fi

if ! node --input-type=module - "$database_url" "$EXPECTED_PROJECT_REF" <<'NODE'
const [connectionString, expectedProjectRef] = process.argv.slice(2);
let parsed;
try {
  parsed = new URL(connectionString);
} catch {
  console.error("The supplied value is not a valid PostgreSQL connection URL.");
  process.exit(1);
}
if (!["postgres:", "postgresql:"].includes(parsed.protocol)) {
  console.error("The connection URL must use postgres:// or postgresql://.");
  process.exit(1);
}
if (parsed.hostname !== `db.${expectedProjectRef}.supabase.co`) {
  console.error("The connection URL does not target the expected Dash Express production project.");
  process.exit(1);
}
if (!parsed.username || !parsed.password) {
  console.error("The connection URL must include a database username and password.");
  process.exit(1);
}
NODE
then
  exit 1
fi

mkdir -p "$OUTPUT_DIR"
timestamp="$(date -u +%Y%m%dT%H%M%SZ)"
output_file="$OUTPUT_DIR/live-schema-$timestamp.sql"
temporary_file="$(mktemp "$OUTPUT_DIR/.live-schema.XXXXXX")"

cleanup_export() {
  rm -f "$temporary_file"
}
trap 'cleanup_export; cleanup' EXIT

printf '%s\n' "Exporting public and private schema definitions (no table data or custom roles)..."
supabase db dump \
  --schema public,private \
  --file "$temporary_file" \
  --remote="$database_url"

if [[ ! -s "$temporary_file" ]] || ! grep -Eiq 'CREATE TABLE|CREATE FOREIGN TABLE' "$temporary_file"; then
  printf '%s\n' "The export is empty or does not contain expected application table definitions." >&2
  exit 1
fi

if grep -Eiq '^[[:space:]]*(COPY[[:space:]]+[^;]+FROM[[:space:]]+stdin|INSERT[[:space:]]+INTO[[:space:]])' "$temporary_file"; then
  printf '%s\n' "The export unexpectedly contains table data statements; refusing to keep it." >&2
  exit 1
fi

mv "$temporary_file" "$output_file"
printf 'Schema export created: %s\n' "$output_file"
printf '%s\n' "Keep this file local and private. Do not commit it or paste its contents into chat."
printf '%s\n' "This dump excludes Supabase-managed schemas and custom roles; Storage, Auth and platform settings require separate reconciliation."
