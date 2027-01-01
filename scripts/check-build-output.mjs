import { readdir, stat } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const projectRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const outputDirectory = path.join(projectRoot, 'dist');
const assetExtensions = new Set([
  '.avif', '.css', '.gif', '.ico', '.jpeg', '.jpg', '.js', '.png',
  '.svg', '.ttf', '.webp', '.woff', '.woff2',
]);

const rootEntries = await readdir(projectRoot, { withFileTypes: true });
const expectedFiles = rootEntries
  .filter((entry) => entry.isFile())
  .filter((entry) => {
    const extension = path.extname(entry.name).toLowerCase();
    return extension === '.html' || assetExtensions.has(extension);
  })
  .map((entry) => entry.name);

const failures = [];
for (const relativePath of expectedFiles) {
  try {
    const info = await stat(path.join(outputDirectory, relativePath));
    if (!info.isFile()) failures.push(`dist/${relativePath} is not a file`);
  } catch {
    failures.push(`dist/${relativePath} is missing`);
  }
}

async function inspectOutput(directory, relativeDirectory = '') {
  for (const entry of await readdir(directory, { withFileTypes: true })) {
    const relativePath = path.join(relativeDirectory, entry.name);
    const fullPath = path.join(directory, entry.name);
    if (entry.isDirectory()) {
      await inspectOutput(fullPath, relativePath);
      continue;
    }
    if (entry.isFile() && /\.(?:sql|md|ya?ml|toml)$/i.test(entry.name)) {
      failures.push(`Unexpected non-frontend file in build output: ${relativePath}`);
    }
  }
}

await inspectOutput(outputDirectory);

if (failures.length) {
  console.error(`Build output check failed (${failures.length} issue(s)):`);
  for (const failure of failures) console.error(`- ${failure}`);
  process.exitCode = 1;
} else {
  const pageCount = expectedFiles.filter((file) => file.toLowerCase().endsWith('.html')).length;
  const assetCount = expectedFiles.length - pageCount;
  console.log(`Build output verified: ${pageCount} HTML pages and ${assetCount} root frontend assets are present; no SQL or documentation files were published.`);
}
