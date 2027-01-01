import { readdir, readFile, stat } from 'node:fs/promises';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const ignored = new Set(['.git', 'node_modules', 'dist', '.next']);
const htmlFiles = [];
const jsFiles = [];

async function walk(directory) {
  for (const entry of await readdir(directory, { withFileTypes: true })) {
    if (entry.isDirectory() && ignored.has(entry.name)) continue;
    const fullPath = path.join(directory, entry.name);
    if (entry.isDirectory()) await walk(fullPath);
    else if (entry.isFile()) {
      if (entry.name.endsWith('.html')) htmlFiles.push(fullPath);
      if (/\.(?:js|mjs|cjs)$/.test(entry.name)) jsFiles.push(fullPath);
    }
  }
}

await walk(root);
const failures = [];

for (const file of htmlFiles) {
  const source = await readFile(file, 'utf8');
  const attributePattern = /\b(?:src|href|poster)\s*=\s*(["'])(.*?)\1/gi;
  for (const match of source.matchAll(attributePattern)) {
    const raw = match[2].trim();
    if (!raw || raw.startsWith('#') || /^(?:[a-z][a-z\d+.-]*:|\/\/)/i.test(raw)) continue;
    let pathname;
    try {
      pathname = decodeURIComponent(raw.split(/[?#]/, 1)[0]);
    } catch {
      failures.push(`${path.relative(root, file)}: invalid URL encoding in ${raw}`);
      continue;
    }
    if (!pathname) continue;
    const relative = pathname.replace(/^\/+/, '');
    const target = path.resolve(root, path.dirname(path.relative(root, file)), relative);
    if (target !== root && !target.startsWith(`${root}${path.sep}`)) {
      failures.push(`${path.relative(root, file)}: path escapes repository: ${raw}`);
      continue;
    }
    let exists = false;
    try {
      const info = await stat(target);
      exists = info.isFile() || (info.isDirectory() && (await stat(path.join(target, 'index.html'))).isFile());
    } catch {
      exists = false;
    }
    if (!exists) failures.push(`${path.relative(root, file)}: missing local asset/link ${raw}`);
  }
}

for (const file of jsFiles) {
  const result = spawnSync(process.execPath, ['--check', file], { encoding: 'utf8' });
  if (result.status !== 0) {
    failures.push(`${path.relative(root, file)}: JavaScript syntax check failed\n${result.stderr || result.stdout}`);
  }
}

if (failures.length) {
  console.error(`Project checks failed (${failures.length} issue(s)):`);
  for (const failure of failures) console.error(`- ${failure}`);
  process.exitCode = 1;
} else {
  console.log(`Project checks passed: ${htmlFiles.length} HTML files and ${jsFiles.length} JavaScript files checked.`);
}
