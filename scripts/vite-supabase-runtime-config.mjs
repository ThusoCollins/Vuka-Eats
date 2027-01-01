/**
 * Injects the Supabase client configuration into every Vite-served HTML page.
 *
 * Development intentionally requires explicit local credentials so running
 * the frontend on localhost cannot silently write to the production project.
 */
function escapeInlineJson(value) {
  return JSON.stringify(value)
    .replace(/</g, '\\u003c')
    .replace(/\u2028/g, '\\u2028')
    .replace(/\u2029/g, '\\u2029');
}

export function createSupabaseRuntimeConfigPlugin({ mode, env, productionConfig }) {
  const fallback = mode === 'production' ? productionConfig : null;
  const url = env?.VITE_SUPABASE_URL || fallback?.url;
  const key = env?.VITE_SUPABASE_KEY || fallback?.key;

  const isLocalDevelopmentUrl = typeof url === 'string'
    && /^http:\/\/(?:localhost|127\.0\.0\.1)(?::\d+)?(?:\/|$)/.test(url);
  const isSecureProductionUrl = typeof url === 'string' && /^https:\/\//.test(url);

  if (typeof url !== 'string' || !/^https?:\/\//.test(url)
      || (mode === 'development' && !isLocalDevelopmentUrl)
      || (mode === 'production' && !isSecureProductionUrl)
      || typeof key !== 'string' || !key.trim()) {
    throw new Error(
      mode === 'development'
        ? 'Local Supabase config is required. Copy .env.example to .env.local and set VITE_SUPABASE_URL and VITE_SUPABASE_KEY from the local Supabase stack.'
        : 'Supabase runtime configuration is incomplete for this build.',
    );
  }

  const distanceCheckoutEnabled = env?.VITE_DISTANCE_CHECKOUT_ENABLED === 'true';
  const config = escapeInlineJson({ url, key: key.trim(), distanceCheckoutEnabled });

  return {
    name: 'dash-express-supabase-runtime-config',
    transformIndexHtml: {
      order: 'pre',
      handler(html) {
        return {
          html,
          tags: [{
            tag: 'script',
            children: `window.DASH_EXPRESS_SUPABASE_CONFIG = Object.freeze(${config});`,
            injectTo: 'head-prepend',
          }],
        };
      },
    },
  };
}
