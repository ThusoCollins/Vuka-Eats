import { readdirSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { defineConfig } from 'vite';

import { staticFrontendAssets } from './scripts/vite-static-assets.mjs';

const projectRoot = path.dirname(fileURLToPath(import.meta.url));
const htmlEntries = Object.fromEntries(
  readdirSync(projectRoot, { withFileTypes: true })
    .filter((entry) => entry.isFile() && entry.name.toLowerCase().endsWith('.html'))
    .map((entry) => [
      path.basename(entry.name, path.extname(entry.name)),
      path.resolve(projectRoot, entry.name),
    ]),
);

export default defineConfig({
  root: projectRoot,
  publicDir: false,
  plugins: [staticFrontendAssets()],
  build: {
    rollupOptions: {
      input: htmlEntries,
    },
  },
});
