import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';

import { createSupabaseRuntimeConfigPlugin } from '../../scripts/vite-supabase-runtime-config.mjs';

const productionConfig = {
  url: 'https://production.example.supabase.co',
  key: 'sb_publishable_production',
};

test('requires explicit local credentials in development', () => {
  assert.throws(
    () => createSupabaseRuntimeConfigPlugin({
      mode: 'development',
      env: {},
      productionConfig,
    }),
    /Local Supabase config is required/,
  );
});

test('injects local Supabase configuration before page scripts', () => {
  const plugin = createSupabaseRuntimeConfigPlugin({
    mode: 'development',
    env: {
      VITE_SUPABASE_URL: 'http://127.0.0.1:54321',
      VITE_SUPABASE_KEY: 'local-anon-key',
    },
    productionConfig,
  });

  const html = '<html><head></head><body></body></html>';
  const result = plugin.transformIndexHtml.handler(html);
  assert.equal(result.html, html);
  assert.equal(result.tags[0].injectTo, 'head-prepend');
  assert.match(result.tags[0].children, /http:\/\/127\.0\.0\.1:54321/);
  assert.match(result.tags[0].children, /local-anon-key/);
  assert.doesNotMatch(result.tags[0].children, /production\.example/);
});

test('distance checkout stays disabled unless explicitly enabled', () => {
  const baseEnv = {
    VITE_SUPABASE_URL: 'http://127.0.0.1:54321',
    VITE_SUPABASE_KEY: 'local-anon-key',
  };
  const disabled = createSupabaseRuntimeConfigPlugin({
    mode: 'development',
    env: baseEnv,
    productionConfig,
  });
  const disabledResult = disabled.transformIndexHtml.handler('');
  assert.match(disabledResult.tags[0].children, /distanceCheckoutEnabled":false/);

  const enabled = createSupabaseRuntimeConfigPlugin({
    mode: 'development',
    env: { ...baseEnv, VITE_DISTANCE_CHECKOUT_ENABLED: 'true' },
    productionConfig,
  });
  const enabledResult = enabled.transformIndexHtml.handler('');
  assert.match(enabledResult.tags[0].children, /distanceCheckoutEnabled":true/);
});

test('uses the existing production project only for production builds', () => {
  const plugin = createSupabaseRuntimeConfigPlugin({
    mode: 'production',
    env: {},
    productionConfig,
  });

  const result = plugin.transformIndexHtml.handler('');
  assert.match(result.tags[0].children, /production\.example/);
  assert.match(result.tags[0].children, /sb_publishable_production/);
});

test('explicit production environment values override the fallback', () => {
  const plugin = createSupabaseRuntimeConfigPlugin({
    mode: 'production',
    env: {
      VITE_SUPABASE_URL: 'https://staging.example.supabase.co',
      VITE_SUPABASE_KEY: 'staging-publishable-key',
    },
    productionConfig,
  });

  const result = plugin.transformIndexHtml.handler('');
  assert.match(result.tags[0].children, /staging\.example/);
  assert.match(result.tags[0].children, /staging-publishable-key/);
  assert.doesNotMatch(result.tags[0].children, /production\.example/);
});

test('escapes script-closing characters in runtime configuration', () => {
  const plugin = createSupabaseRuntimeConfigPlugin({
    mode: 'development',
    env: {
      VITE_SUPABASE_URL: 'http://localhost:54321',
      VITE_SUPABASE_KEY: '</script><script>alert(1)</script>',
    },
    productionConfig,
  });

  const result = plugin.transformIndexHtml.handler('');
  assert.doesNotMatch(result.tags[0].children, /<\/script>/i);
  assert.match(result.tags[0].children, /\\u003c\/script>/i);
});

test('rejects non-HTTP endpoints and missing keys', () => {
  assert.throws(() => createSupabaseRuntimeConfigPlugin({
    mode: 'development',
    env: { VITE_SUPABASE_URL: 'javascript:alert(1)', VITE_SUPABASE_KEY: 'key' },
    productionConfig,
  }), /Local Supabase config is required/);

  assert.throws(() => createSupabaseRuntimeConfigPlugin({
    mode: 'development',
    env: { VITE_SUPABASE_URL: 'https://agcsxakvhsxwftrmemyz.supabase.co', VITE_SUPABASE_KEY: 'production-key' },
    productionConfig,
  }), /Local Supabase config is required/);

  assert.throws(() => createSupabaseRuntimeConfigPlugin({
    mode: 'production',
    env: { VITE_SUPABASE_URL: 'http://production.example.supabase.co', VITE_SUPABASE_KEY: 'key' },
    productionConfig,
  }), /configuration is incomplete/);

  assert.throws(() => createSupabaseRuntimeConfigPlugin({
    mode: 'development',
    env: { VITE_SUPABASE_URL: 'http://localhost:54321' },
    productionConfig,
  }), /Local Supabase config is required/);
});


test('local Supabase config is isolated and matches the live PostgreSQL major version', async () => {
  const source = await readFile(new URL('../../supabase/config.jsonc', import.meta.url), 'utf8');
  const config = JSON.parse(source);

  assert.equal(config.project_id, 'dash-express-local');
  assert.equal(config.db.major_version, 17);
  assert.equal(config.db.seed.enabled, true);
  assert.deepEqual(config.db.seed.sql_paths, ['./seed.sql']);
  assert.equal(config.auth.site_url, 'http://localhost:5173');
  assert.ok(config.auth.additional_redirect_urls.includes('http://127.0.0.1:5173'));
});


test('distance checkout is disabled by default and only enabled by an explicit build flag', () => {
  const disabled = createSupabaseRuntimeConfigPlugin({
    mode: 'production',
    env: {},
    productionConfig,
  });
  const disabledScript = disabled.transformIndexHtml.handler('').tags[0].children;
  assert.match(disabledScript, /"distanceCheckoutEnabled":false/);

  const enabled = createSupabaseRuntimeConfigPlugin({
    mode: 'production',
    env: { VITE_DISTANCE_CHECKOUT_ENABLED: 'true' },
    productionConfig,
  });
  const enabledScript = enabled.transformIndexHtml.handler('').tags[0].children;
  assert.match(enabledScript, /"distanceCheckoutEnabled":true/);

  const invalidValue = createSupabaseRuntimeConfigPlugin({
    mode: 'production',
    env: { VITE_DISTANCE_CHECKOUT_ENABLED: '1' },
    productionConfig,
  });
  assert.match(invalidValue.transformIndexHtml.handler('').tags[0].children, /"distanceCheckoutEnabled":false/);
});
