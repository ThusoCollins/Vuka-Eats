import { readdirSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { defineConfig, loadEnv } from 'vite';

import { staticFrontendAssets } from './scripts/vite-static-assets.mjs';
import { createSupabaseRuntimeConfigPlugin } from './scripts/vite-supabase-runtime-config.mjs';

const projectRoot = path.dirname(fileURLToPath(import.meta.url));
const htmlEntries = Object.fromEntries(
  readdirSync(projectRoot, { withFileTypes: true })
    .filter((entry) => entry.isFile() && entry.name.toLowerCase().endsWith('.html'))
    .map((entry) => [
      path.basename(entry.name, path.extname(entry.name)),
      path.resolve(projectRoot, entry.name),
    ]),
);

const productionSupabaseConfig = {
  url: 'https://agcsxakvhsxwftrmemyz.supabase.co',
  key: 'sb_publishable_bJztX0nP_DCN3GUqDHX9OA_aL856V68',
};

export default defineConfig(({ mode }) => {
  const env = loadEnv(mode, projectRoot, 'VITE_');

  return {
    root: projectRoot,
    base: mode === 'production' ? '/Vuka-Eats/' : '/',
    publicDir: false,
    plugins: [
      createSupabaseRuntimeConfigPlugin({
        mode,
        env,
        productionConfig: productionSupabaseConfig,
      }),
      staticFrontendAssets(),
    ],
    build: {
      rollupOptions: {
        input: htmlEntries,
      },
    },
  };
});
