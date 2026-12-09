#!/usr/bin/env node
//
// Generates a manifest of all image asset paths (relative to each app's public/).
// These manifests are committed to the repo so that contributors and Docker
// Compose users can download images from the CDN without needing AWS credentials.
//
// One manifest per frontend: frontend/ and the third edition's frontend-3ed/.
//
// Usage:
//   node scripts/generate-manifest.cjs            # rewrite both manifests
//   node scripts/generate-manifest.cjs --check    # exit 1 if either is stale
//
// --check writes nothing. It exists so a deploy can tell, without touching the
// working tree, whether the committed manifest still describes the image tree
// -- a manifest left behind is what makes `make fetch-images` hand a fresh
// checkout a set of images the app no longer asks for.
//
const fs = require('fs');
const path = require('path');

const APPS = ['frontend', 'frontend-3ed'];
const CHECK_ONLY = process.argv.includes('--check');

function walkDir(dir, excluded) {
  const results = [];
  if (!fs.existsSync(dir)) return results;

  const entries = fs.readdirSync(dir, { withFileTypes: true });
  for (const entry of entries) {
    if (entry.name === '.DS_Store') continue;
    const fullPath = path.join(dir, entry.name);
    if (excluded.has(fullPath)) continue;
    if (entry.isDirectory()) {
      results.push(...walkDir(fullPath, excluded));
    } else {
      results.push(fullPath);
    }
  }
  return results;
}

function generate(app) {
  const publicDir = path.join(__dirname, '..', app, 'public');
  const imgDir = path.join(publicDir, 'img');
  const outputFile = path.join(__dirname, '..', app, 'image-manifest.json');

  // Directories under img/ that are never synced to the CDN. img/custom holds
  // custom card art written by the dev server; img/reports holds screenshots
  // attached to bug reports. Both are written at runtime, local-only and
  // gitignored, so neither belongs in the fetchable asset list.
  const excluded = new Set([
    path.join(imgDir, 'custom'),
    path.join(imgDir, 'reports'),
  ]);

  // Walk all files under img/ and group by their immediate parent directory.
  // This covers both gitignored assets (cards, portraits, …) and git-tracked
  // UI assets (tokens, slots, icons, …) so the full set can be fetched from
  // the CDN without a git clone.
  const manifest = {};

  for (const absPath of walkDir(imgDir, excluded)) {
    const relPath = path.relative(publicDir, absPath);
    const dirKey = path.relative(publicDir, path.dirname(absPath));
    if (!manifest[dirKey]) manifest[dirKey] = [];
    manifest[dirKey].push(relPath);
  }

  // Stable sort: keys alphabetically, files within each key alphabetically
  const sortedManifest = {};
  let totalCount = 0;
  for (const key of Object.keys(manifest).sort()) {
    sortedManifest[key] = manifest[key].sort();
    totalCount += sortedManifest[key].length;
  }

  const next = JSON.stringify(sortedManifest, null, 2) + '\n';

  if (CHECK_ONLY) {
    const current = fs.existsSync(outputFile) ? fs.readFileSync(outputFile, 'utf8') : '';
    if (current === next) return true;

    // Report the drift rather than just the verdict: "3 added, 1 removed" is
    // actionable, "stale" sends you to a 38,000-line diff to find out why.
    const before = current ? JSON.parse(current) : {};
    const flat = (m) => new Set(Object.values(m).flat());
    const had = flat(before);
    const has = flat(sortedManifest);
    const added = [...has].filter((f) => !had.has(f));
    const removed = [...had].filter((f) => !has.has(f));
    console.error(
      `${outputFile} is out of date: ${added.length} added, ${removed.length} removed`
    );
    for (const f of added.slice(0, 10)) console.error(`  + ${f}`);
    if (added.length > 10) console.error(`  + ... and ${added.length - 10} more`);
    for (const f of removed.slice(0, 10)) console.error(`  - ${f}`);
    if (removed.length > 10) console.error(`  - ... and ${removed.length - 10} more`);
    return false;
  }

  fs.writeFileSync(outputFile, next);
  console.log(`Wrote ${totalCount} files across ${Object.keys(sortedManifest).length} directories to ${outputFile}`);
  return true;
}

let ok = true;
for (const app of APPS) ok = generate(app) && ok;
if (CHECK_ONLY) {
  if (ok) console.log('image manifests are up to date');
  process.exit(ok ? 0 : 1);
}
