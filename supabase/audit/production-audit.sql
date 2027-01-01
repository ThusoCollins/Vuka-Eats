-- Dash Express / Vuka Eats: read-only production catalog audit.
-- Run with a read-only database role where possible.
-- This file contains SELECT statements only. It does not modify the database.

-- 1. Public tables, RLS state and policy counts.
SELECT
  n.nspname AS schema_name,
  c.relname AS table_name,
  c.relrowsecurity AS rls_enabled,
  c.relforcerowsecurity AS force_rls,
  COUNT(p.policyname) AS policy_count
FROM pg_class AS c
JOIN pg_namespace AS n ON n.oid = c.relnamespace
LEFT JOIN pg_policies AS p
  ON p.schemaname = n.nspname
 AND p.tablename = c.relname
WHERE n.nspname = 'public'
  AND c.relkind IN ('r', 'p')
GROUP BY n.nspname, c.relname, c.relrowsecurity, c.relforcerowsecurity
ORDER BY c.relname;

-- 2. RLS policy definitions. Permissive policies combine with OR semantics.
SELECT
  schemaname,
  tablename,
  policyname,
  permissive,
  roles,
  cmd,
  qual AS using_expression,
  with_check
FROM pg_policies
WHERE schemaname IN ('public', 'storage')
ORDER BY schemaname, tablename, policyname;

-- 3. SECURITY DEFINER functions, execution grants and search_path configuration.
SELECT
  n.nspname AS schema_name,
  p.proname AS function_name,
  pg_get_function_identity_arguments(p.oid) AS arguments,
  pg_get_userbyid(p.proowner) AS owner_name,
  p.prosecdef AS security_definer,
  p.prorettype::regtype AS return_type,
  CASE
    WHEN p.prorettype = 'trigger'::regtype THEN 'trigger-only'
    ELSE 'rpc-capable'
  END AS invocation_class,
  p.proconfig AS function_settings,
  has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_can_execute,
  has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_can_execute,
  pg_get_functiondef(p.oid) AS definition
FROM pg_proc AS p
JOIN pg_namespace AS n ON n.oid = p.pronamespace
WHERE n.nspname NOT IN ('pg_catalog', 'information_schema')
  AND p.prosecdef
ORDER BY n.nspname, p.proname, pg_get_function_identity_arguments(p.oid);

-- 4. Explicit API-role table privileges. Review before changing grants.
SELECT
  table_schema,
  table_name,
  grantee,
  privilege_type,
  is_grantable
FROM information_schema.role_table_grants
WHERE table_schema IN ('public', 'storage')
  AND grantee IN ('anon', 'authenticated', 'PUBLIC')
ORDER BY table_schema, table_name, grantee, privilege_type;

-- 5. Foreign keys without a valid index whose leading columns cover the FK.
SELECT
  conrelid::regclass AS table_name,
  conname AS foreign_key_name,
  pg_get_constraintdef(oid) AS foreign_key_definition
FROM pg_constraint AS fk
WHERE contype = 'f'
  AND connamespace = 'public'::regnamespace
  AND NOT EXISTS (
    SELECT 1
    FROM pg_index AS idx
    WHERE idx.indrelid = fk.conrelid
      AND idx.indisvalid
      AND idx.indisready
      AND (
        SELECT array_agg(key_col.attnum::smallint ORDER BY key_col.ordinality)
        FROM unnest(idx.indkey::smallint[]) WITH ORDINALITY AS key_col(attnum, ordinality)
        WHERE key_col.ordinality <= cardinality(fk.conkey)
      ) = fk.conkey
  )
ORDER BY conrelid::regclass::text, conname;

-- 6. Non-internal triggers and their implementation functions.
SELECT
  n.nspname AS schema_name,
  c.relname AS table_name,
  t.tgname AS trigger_name,
  p.proname AS function_name,
  t.tgenabled AS enabled_state,
  pg_get_triggerdef(t.oid) AS trigger_definition
FROM pg_trigger AS t
JOIN pg_class AS c ON c.oid = t.tgrelid
JOIN pg_namespace AS n ON n.oid = c.relnamespace
JOIN pg_proc AS p ON p.oid = t.tgfoid
WHERE NOT t.tgisinternal
  AND n.nspname = 'public'
ORDER BY c.relname, t.tgname;

-- 7. Installed extensions.
SELECT
  e.extname,
  e.extversion,
  n.nspname AS schema_name
FROM pg_extension AS e
JOIN pg_namespace AS n ON n.oid = e.extnamespace
ORDER BY e.extname;

-- 8. Storage bucket metadata (no object names or customer file contents).
SELECT
  id,
  name,
  public,
  file_size_limit,
  allowed_mime_types
FROM storage.buckets
ORDER BY name;
