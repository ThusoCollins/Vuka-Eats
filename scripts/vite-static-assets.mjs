import { copyFile, mkdir, readdir } from 'node:fs/promises';
import path from 'node:path';

const FRONTEND_ASSET_EXTENSIONS = new Set([
  '.avif', '.css', '.gif', '.ico', '.jpeg', '.jpg', '.js', '.png',
  '.svg', '.ttf', '.webp', '.woff', '.woff2',
]);

export function staticFrontendAssets() {
  let projectRoot;
  let outputDirectory;

  return {
    name: 'dash-express-static-assets',
    apply: 'build',

    configResolved(config) {
      projectRoot = config.root;
      outputDirectory = path.resolve(projectRoot, config.build.outDir);
    },

    async writeBundle() {
      const entries = await readdir(projectRoot, { withFileTypes: true });

      for (const entry of entries) {
        if (!entry.isFile()) continue;
        if (!FRONTEND_ASSET_EXTENSIONS.has(path.extname(entry.name).toLowerCase())) continue;

        const source = path.join(projectRoot, entry.name);
        const destination = path.join(outputDirectory, entry.name);
        await mkdir(path.dirname(destination), { recursive: true });
        await copyFile(source, destination);
      }
    },
  };
}
