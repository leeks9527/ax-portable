// normalize-workspace.mjs - make stored workspace paths valid on the current OS
//
// The workspace registry keeps absolute paths. On a portable stick those are
// written by whichever OS ran last, so the other OS sees a path it cannot
// resolve and every session create/open fails with ENOENT.
//
// Usage:
//   node normalize-workspace.mjs --home <DSH_HOME> [--dry-run]
//
// Rewrites only paths that clearly belong to this stick:
//   <any>/state/dsh/bot/workspace   -> <home>/bot/workspace
//   <any>/workspace                 -> <stick-root>/workspace   (stick root = 3 levels above home)
// Everything else is left alone and reported.

import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';

const args = process.argv.slice(2);
const get = (name) => {
  const i = args.indexOf(name);
  return i >= 0 ? args[i + 1] : undefined;
};
const home = get('--home') ?? process.env.DSH_HOME;
const dry = args.includes('--dry-run');
if (!home) {
  console.error('normalize-workspace: --home <DSH_HOME> is required');
  process.exit(2);
}

const file = join(home, 'storages', 'workspace.json');
if (!existsSync(file)) {
  console.log('normalize-workspace: no workspace registry, nothing to do');
  process.exit(0);
}

const stickRoot = dirname(dirname(resolve(home)));      // <root>/state/dsh -> <root>
const botWorkspace = join(home, 'bot', 'workspace');
const userWorkspace = join(stickRoot, 'workspace');

const raw = readFileSync(file, 'utf8').replace(/^\uFEFF/, '');
let doc;
try { doc = JSON.parse(raw); } catch (error) {
  console.error('normalize-workspace: cannot parse ' + file + ': ' + error.message);
  process.exit(1);
}

const fwd = (p) => String(p).replace(/\\/g, '/');
const samePath = (a, b) => fwd(a).toLowerCase() === fwd(b).toLowerCase();

const table = doc?.tables?.workspaces;
if (!table) {
  console.log('normalize-workspace: registry has no workspaces table');
  process.exit(0);
}

let changed = 0;
for (const [id, record] of Object.entries(table)) {
  if (!record || typeof record.path !== 'string') continue;
  const p = fwd(record.path);
  let next;
  if (p.endsWith('state/dsh/bot/workspace')) next = botWorkspace;
  else if (p.endsWith('/workspace')) next = userWorkspace;

  if (next === undefined) {
    console.log(`normalize-workspace: keep ${record.path} (not a stick path)`);
    continue;
  }
  if (samePath(record.path, next)) {
    console.log(`normalize-workspace: ok   ${record.path}`);
    continue;
  }
  console.log(`normalize-workspace: fix  ${record.path}  ->  ${next}`);
  if (!dry) { record.path = next; changed += 1; }
}

if (!dry && changed > 0) {
  writeFileSync(file, JSON.stringify(doc, null, 2) + '\n', 'utf8');
  console.log(`normalize-workspace: rewrote ${changed} path(s) in ${file}`);
} else if (dry) {
  console.log('normalize-workspace: dry run, file untouched');
} else {
  console.log('normalize-workspace: nothing to change');
}
