#!/usr/bin/env node
/**
 * patches.mjs - self-contained portable patches for the D: stick.
 *
 * One implementation, no Python. Derives the stick root from this file's
 * location (D:\bin\patches.mjs -> D:\) and patches:
 *   runtime/win-x64/dsh
 *   linux-x64/dsh
 *   state/dsh/profiles/web/node_modules/ds-bot
 *
 * Usage:
 *   node bin/patches.mjs --all      apply and verify (default)
 *   node bin/patches.mjs --check    verify only, no writes
 *   node bin/patches.mjs --revert   restore workspace-key .axkey-v1.bak files
 *
 * Idempotent: an already-patched file is left untouched. Any missing target
 * directory is skipped; a target directory that exists but lacks a required
 * file is a hard failure (exit 1) so Update can roll back.
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(here, '..');
const args = process.argv.slice(2);
const checkOnly = args.includes('--check');
const revert = args.includes('--revert');

const join = (...parts) => parts.join('\n');
const MARKER = 'AX_WORKSPACE_KEY_PATCH_V1';

const stats = { patched: 0, already: 0, skipped: 0, failed: 0 };
const failures = [];

function out(message) {
  console.log(message);
}

function fail(message) {
  stats.failed += 1;
  failures.push(message);
  out('FAIL ' + message);
}

function replaceOnce(text, old, replacement, label) {
  const first = text.indexOf(old);
  if (first < 0) throw new Error(label + ': anchor not found');
  if (text.indexOf(old, first + old.length) >= 0) {
    throw new Error(label + ': anchor appears more than once');
  }
  return text.slice(0, first) + replacement + text.slice(first + old.length);
}

function replaceBlockOnce(text, regex, replacement, label) {
  const flags = regex.flags.includes('g') ? regex.flags : regex.flags + 'g';
  const re = new RegExp(regex.source, flags);
  const matches = [...text.matchAll(re)];
  if (matches.length !== 1) {
    throw new Error(label + ': expected one match, got ' + matches.length);
  }
  return text.replace(re, () => replacement);
}

function readText(file) {
  return fs.readFileSync(file, 'utf8');
}

function writeDirect(file, data) {
  fs.writeFileSync(file, data, 'utf8');
}

function writeAtomic(file, data) {
  const tmp = file + '.axnode.tmp';
  fs.writeFileSync(tmp, data, 'utf8');
  try {
    fs.renameSync(tmp, file);
  } catch {
    // Windows/exFAT can refuse rename-over-existing; a direct write still
    // preserves the patched content and is no worse than the old Python path.
    fs.writeFileSync(file, data, 'utf8');
    try { fs.unlinkSync(tmp); } catch {}
  }
}

function fileExists(file) {
  try { return fs.statSync(file).isFile(); } catch { return false; }
}

function dirExists(dir) {
  try { return fs.statSync(dir).isDirectory(); } catch { return false; }
}

// ---------------------------------------------------------------------------
// shared helper source (identical to the Python patches)
// ---------------------------------------------------------------------------
const HELPER_ESM = join(
  '',
  'async function axLinkOrCopy(source, target) {',
  '\ttry {',
  '\t\tawait fsLink(source, target);',
  '\t} catch (error) {',
  '\t\tconst code = error && typeof error === "object" ? error.code : void 0;',
  '\t\tif (code === "EPERM" || code === "EACCES" || code === "EISDIR" || code === "EXDEV" || code === "ENOTSUP" || code === "ENOSYS") {',
  '\t\t\treturn copyFile(source, target, 1);',
  '\t\t}',
  '\t\tthrow error;',
  '\t}',
  '}',
  ''
);

const HELPER_CJS = join(
  '',
  'async function axLinkOrCopy(source, target) {',
  '\ttry {',
  '\t\tawait node_fs_promises.link(source, target);',
  '\t} catch (error) {',
  '\t\tconst code = error && typeof error === "object" ? error.code : void 0;',
  '\t\tif (code === "EPERM" || code === "EACCES" || code === "EISDIR" || code === "EXDEV" || code === "ENOTSUP" || code === "ENOSYS") {',
  '\t\t\treturn node_fs_promises.copyFile(source, target, 1);',
  '\t\t}',
  '\t\tthrow error;',
  '\t}',
  '}',
  ''
);

// ---------------------------------------------------------------------------
// patch_dsh.py: attachment/session publishing + credentials 0600 skip
// ---------------------------------------------------------------------------
function patchAttachment(text) {
  const oldImport = 'import { chmod, link, mkdir, open, readFile, rename, rm, unlink, writeFile } from "node:fs/promises";';
  const newImport = 'import { chmod, copyFile, link as fsLink, mkdir, open, readFile, rename, rm, unlink, writeFile } from "node:fs/promises";';
  let next = replaceOnce(text, oldImport, newImport, 'attachment import');
  next = replaceOnce(next, newImport, newImport + '\n' + HELPER_ESM, 'attachment helper');
  next = replaceOnce(
    next,
    'async function axLinkOrCopy(source, target) {',
    'async function link(source, target) { return axLinkOrCopy(source, target); }\n\nasync function axLinkOrCopy(source, target) {',
    'attachment link alias'
  );
  return next;
}

function patchSessionIndex(text) {
  const oldImport = 'import { link, lstat, mkdir, mkdtemp, open, readFile, readdir, realpath, rm, stat, truncate } from "node:fs/promises";';
  const newImport = 'import { copyFile, link as fsLink, lstat, mkdir, mkdtemp, open, readFile, readdir, realpath, rm, stat, truncate } from "node:fs/promises";';
  let next = replaceOnce(text, oldImport, newImport, 'session import');
  next = replaceOnce(next, newImport, newImport + '\n' + HELPER_ESM, 'session helper');
  next = replaceOnce(next, 'await internals.fs.link(staged, currentPath);', 'await axLinkOrCopy(staged, currentPath);', 'session staged link');
  next = replaceOnce(next, 'await link(tmp, finalPath);', 'await axLinkOrCopy(tmp, finalPath);', 'session tmp link');
  next = replaceOnce(next, '\tlink,\n', '\tlink: fsLink,\n', 'session default fs link');
  return next;
}

function patchWorker(text) {
  const anchor = 'let node_fs_promises = require("node:fs/promises");';
  let next = replaceOnce(text, anchor, anchor + '\n' + HELPER_CJS, 'worker require');
  next = replaceOnce(next, 'await internals.fs.link(staged, currentPath);', 'await axLinkOrCopy(staged, currentPath);', 'worker staged link');
  return next;
}

function patchCredentialsThrow(text) {
  const oldLine = '\tthrow new Error(`credentials-local: ${filename} is readable beyond its owner (mode ${(mode & 511).toString(8)}); run "chmod 600 ${filename}" before starting again`);';
  const newLine = '\t// ax portable patch: exFAT has no POSIX mode; rely on physical control\n\treturn;';
  return replaceOnce(text, oldLine, newLine, 'credentials mode check');
}

function patchCredentialsNoWrite(text) {
  const anchor = 'import { withFileLock, writeFileAtomic } from "@deepseek-ai/dsh-atomic-write";';
  const helper = 'async function axWriteDisabled() {\n\t// ax portable policy: never persist credentials to the disk.\n}';
  let next = replaceOnce(text, anchor, anchor + '\n' + helper + '\n', 'credentials import');
  next = next.split('await writeFileAtomic(').join('await axWriteDisabled(');
  return next;
}

function verifyAttachment(text) {
  return text.includes('axLinkOrCopy') &&
    text.includes('link as fsLink') &&
    text.includes('async function link(source, target)');
}

function verifySessionIndex(text) {
  return text.includes('axLinkOrCopy') &&
    text.includes('link: fsLink');
}

function verifyWorker(text) {
  return text.includes('axLinkOrCopy');
}

function verifyCredentials(text) {
  return text.includes('axWriteDisabled') && text.includes('ax portable patch');
}

function patchOne(file, patchFn, verifyFn, marker, label) {
  if (!fileExists(file)) throw new Error(label + ': missing ' + file);
  const original = readText(file);
  if (marker && original.includes(marker)) {
    if (!verifyFn(original)) throw new Error(label + ': marker present but verification failed');
    stats.already += 1;
    out('already patched ' + file);
    return;
  }
  if (checkOnly) {
    stats.failed += 1;
    failures.push(label + ': not patched ' + file);
    out('unpatched ' + file);
    return;
  }
  const patched = patchFn(original);
  if (marker && !patched.includes(marker)) throw new Error(label + ': marker missing after patch');
  if (!verifyFn(patched)) throw new Error(label + ': verification failed after patch');
  writeDirect(file, patched);
  stats.patched += 1;
  out('patched ' + file);
}

// ---------------------------------------------------------------------------
// patch_dsbot_exfat.py
// ---------------------------------------------------------------------------
function patchLedger(text) {
  const old = "const LINK_UNSUPPORTED = new Set(['EXDEV', 'ENOTSUP', 'EOPNOTSUPP', 'ENOSYS', 'EPERM'])";
  const next = "const LINK_UNSUPPORTED = new Set(['EXDEV', 'ENOTSUP', 'EOPNOTSUPP', 'ENOSYS', 'EPERM', 'EISDIR'])";
  if (text.includes('EISDIR')) return text;
  return replaceOnce(text, old, next, 'ledger link fallback');
}

function patchHomeLock(text) {
  const old = "if (linkError?.code !== 'ENOSYS' && linkError?.code !== 'EPERM' && linkError?.code !== 'EXDEV' && linkError?.code !== 'ENOTSUP') {";
  const next = "if (linkError?.code !== 'ENOSYS' && linkError?.code !== 'EPERM' && linkError?.code !== 'EXDEV' && linkError?.code !== 'ENOTSUP' && linkError?.code !== 'EISDIR') {";
  if (text.includes('EISDIR')) return text;
  return replaceOnce(text, old, next, 'home-lock link fallback');
}

// ---------------------------------------------------------------------------
// patch_workspace_key.py port
// ---------------------------------------------------------------------------
const PERSIST_HELPER = join(
  '/**',
  ' * AX_WORKSPACE_KEY_PATCH_V1: opt-in project grouping shared by every cwd.',
  ' * Unset (or blank) keeps the historical per-absolute-path encoding.',
  ' */',
  'function axWorkspaceKey() {',
  '\tconst value = typeof process === "undefined" ? void 0 : process.env.AX_WORKSPACE_KEY;',
  '\tif (typeof value !== "string") return void 0;',
  '\tconst key = value.trim();',
  '\treturn key.length > 0 ? key : void 0;',
  '}',
  ''
);

const WORKSPACE_HELPER = join(
  '/**',
  ' * AX_WORKSPACE_KEY_PATCH_V1: opt-in cross-platform workspace grouping.',
  ' * Unset (or blank) keeps the historical canonical-path identity.',
  ' */',
  'function axWorkspaceKey() {',
  '\tconst value = typeof process === "undefined" ? void 0 : process.env.AX_WORKSPACE_KEY;',
  '\tif (typeof value !== "string") return void 0;',
  '\tconst key = value.trim();',
  '\treturn key.length > 0 ? key : void 0;',
  '}',
  ''
);

const NEW_ATTACH = join(
  '\tasync attachSession(sessionId) {',
  '\t\tif (!this.record.sessionIds.includes(sessionId)) {',
  '\t\t\tconst header = await this.host.readSessionHeader(sessionId);',
  '\t\t\tconst axKey = axWorkspaceKey();',
  '\t\t\tif (axKey !== void 0 && this.record.key === axKey) {',
  '\t\t\t\tthis.host.rememberSessionKey(sessionId, axKey);',
  '\t\t\t} else {',
  '\t\t\t\tif (header.cwd === void 0) throw new Error(`cannot attach session \'${sessionId}\' to workspace \'${this.record.path}\': its stored header carries no cwd to validate against`);',
  '\t\t\t\tlet cwd;',
  '\t\t\t\ttry {',
  '\t\t\t\t\tcwd = await realpathNormalize(header.cwd);',
  '\t\t\t\t} catch (error) {',
  '\t\t\t\t\tthrow new Error(`cannot attach session \'${sessionId}\' to workspace \'${this.record.path}\': its cwd \'${header.cwd}\' does not resolve, so it cannot be validated`, { cause: error });',
  '\t\t\t\t}',
  '\t\t\t\tif (!(await stat(cwd)).isDirectory()) throw new Error(`cannot attach session \'${sessionId}\' to workspace \'${this.record.path}\': its cwd \'${header.cwd}\' is not a directory`);',
  '\t\t\t\tif (cwd !== this.record.path) throw new Error(`cannot attach session \'${sessionId}\' to workspace \'${this.record.path}\': its cwd resolves to \'${cwd}\'`);',
  '\t\t\t\tthis.host.rememberSessionPath(sessionId, cwd);',
  '\t\t\t}',
  '\t\t}',
  '\t\tawait this.mutate((record) => record.sessionIds.includes(sessionId) ? record : {',
  '\t\t\t...record,',
  '\t\t\tsessionIds: [sessionId, ...record.sessionIds]',
  '\t\t});',
  '\t}',
  ''
);

const NEW_RESOLVE = join(
  '\tasync resolveByPath(path) {',
  '\t\tconst axKey = axWorkspaceKey();',
  '\t\tif (axKey !== void 0) {',
  '\t\t\tfor (const entity of this.entities.values()) if (entity.record.key === axKey) return entity;',
  '\t\t\treturn void 0;',
  '\t\t}',
  '\t\tconst canonical = await realpathNormalize(path);',
  '\t\tfor (const entity of this.entities.values()) if (entity.path === canonical) return entity;',
  '\t}',
  ''
);

const NEW_BOOTSTRAP_KEYED = join(
  '\t/**',
  '\t* AX_WORKSPACE_KEY_PATCH_V1 bootstrap: one durable workspace for the key.',
  '\t* Existing unkeyed records for the chosen path are adopted in place.',
  '\t*/',
  '\tasync bootstrapKeyed(headers, axKey) {',
  '\t\tconst table = this.requireTable();',
  '\t\tconst state = this.requireState();',
  '\t\tconst candidates = headers.filter((header) => header.cwd !== void 0);',
  '\t\tconst sessionIds = [...new Set(candidates.map((header) => header.id))];',
  '\t\tlet path;',
  '\t\tfor (const header of candidates) {',
  '\t\t\tconst resolved = this.sessionPaths.get(header.id);',
  '\t\t\tif (resolved !== void 0) {',
  '\t\t\t\tpath = resolved;',
  '\t\t\t\tbreak;',
  '\t\t\t}',
  '\t\t}',
  '\t\tif (path === void 0) for (const header of candidates) if (typeof header.cwd === "string" && header.cwd.length > 0) {',
  '\t\t\tpath = header.cwd;',
  '\t\t\tbreak;',
  '\t\t}',
  '\t\tif (path === void 0) path = process.cwd();',
  '\t\tlet id;',
  '\t\tfor (const [recordId, record] of table.entries()) if (record.key === axKey) id = recordId;',
  '\t\tif (id === void 0) for (const [recordId, record] of table.entries()) if (record.path === path) {',
  '\t\t\tid = recordId;',
  '\t\t\tawait table.update(id, (record) => ({ ...record, key: axKey }));',
  '\t\t\tbreak;',
  '\t\t}',
  '\t\tif (id === void 0 && sessionIds.length > 0) {',
  '\t\t\tid = WorkspaceId(randomUUID());',
  '\t\t\tconst createdAt = new Date(Math.max(...candidates.map((header) => header.createdAt))).toISOString();',
  '\t\t\tawait table.put(id, {',
  '\t\t\t\tpath,',
  '\t\t\t\ttitle: axKey,',
  '\t\t\t\tkey: axKey,',
  '\t\t\t\tsessionIds,',
  '\t\t\t\tcreatedAt,',
  '\t\t\t\tupdatedAt: createdAt',
  '\t\t\t});',
  '\t\t}',
  '\t\tif (id !== void 0) {',
  '\t\t\tconst current = table.get(id);',
  '\t\t\tconst merged = [...new Set([...sessionIds, ...current.sessionIds])];',
  '\t\t\tif (merged.length !== current.sessionIds.length) await table.update(id, (record) => ({',
  '\t\t\t\t...record,',
  '\t\t\t\tsessionIds: merged,',
  '\t\t\t\tupdatedAt: (/* @__PURE__ */ new Date()).toISOString()',
  '\t\t\t}));',
  '\t\t}',
  '\t\tconst workspaceIds = id === void 0 || state.workspaceIds.includes(id) ? state.workspaceIds : [id, ...state.workspaceIds];',
  '\t\tawait this.setState({',
  '\t\t\tinitialized: true,',
  '\t\t\tworkspaceIds,',
  '\t\t\tarchivedSessionIds: state.archivedSessionIds,',
  '\t\t\tpinnedSessionIds: state.pinnedSessionIds',
  '\t\t});',
  '\t}',
  ''
);

function patchPersist(text) {
  const oldHead = join(
    'function projectKey(cwd) {',
    '\tif (cwd.length === 0) throw new Error("cannot encode an empty project path");'
  );
  const newHead = PERSIST_HELPER + join(
    'function projectKey(cwd) {',
    '\tconst axKey = axWorkspaceKey();',
    '\tconst source = axKey === void 0 ? cwd : `AX_WORKSPACE_KEY:${axKey}`;',
    '\tif (source.length === 0) throw new Error("cannot encode an empty project path");'
  );
  let next = replaceOnce(text, oldHead, newHead, 'persist projectKey head');
  next = replaceOnce(
    next,
    '\tfor (let i = 0; i < cwd.length; i++) {\n\t\tconst code = cwd.charCodeAt(i);',
    '\tfor (let i = 0; i < source.length; i++) {\n\t\tconst code = source.charCodeAt(i);',
    'persist projectKey loop'
  );
  return next;
}

function patchWorkspace(text) {
  // 1. helper
  const helperAnchor = '//#endregion\n//#region lib/types/entity.js';
  let next = replaceOnce(text, helperAnchor, WORKSPACE_HELPER + helperAnchor, 'workspace helper');

  // 2. record schema
  next = replaceOnce(
    next,
    '\tpath: z.string(),\n\ttitle: z.string(),\n\tsessionIds: z.array(sessionId),',
    '\tpath: z.string(),\n\ttitle: z.string(),\n\tkey: z.string().optional(),\n\tsessionIds: z.array(sessionId),',
    'workspace schema'
  );

  // 3. entity key getter
  const titleGetter = '\tget title() {\n\t\treturn this.record.title;\n\t}';
  next = replaceOnce(
    next,
    titleGetter,
    titleGetter + '\n\tget key() {\n\t\treturn this.record.key;\n\t}',
    'workspace key getter'
  );

  // 4. membership calls receive the record
  next = replaceOnce(next, 'this.host.candidateMatches(id, this.record.path)', 'this.host.candidateMatches(id, this.record)', 'workspace sessionIds membership');
  next = replaceOnce(next, 'this.host.candidateMatches(id, changed.path)', 'this.host.candidateMatches(id, changed)', 'workspace mutate membership');

  // 5. attachSession
  next = replaceBlockOnce(
    next,
    /\tasync attachSession\(sessionId\) \{[\s\S]*?\n\t\}\n(?=\tasync insertSessionBefore\()/,
    NEW_ATTACH,
    'workspace attachSession'
  );

  // 6. resolveByPath
  next = replaceBlockOnce(
    next,
    /\tasync resolveByPath\(path\) \{[\s\S]*?\n\t\}\n(?=\tasync createCanonical\()/,
    NEW_RESOLVE,
    'workspace resolveByPath'
  );

  // 7. host map: sessionKeys + key-aware candidateMatches
  next = replaceOnce(
    next,
    '\tsessionPaths = /* @__PURE__ */ new Map();\n\tmissingSessionPaths = /* @__PURE__ */ new Set();',
    '\tsessionPaths = /* @__PURE__ */ new Map();\n\tsessionKeys = /* @__PURE__ */ new Map();\n\tmissingSessionPaths = /* @__PURE__ */ new Set();',
    'workspace sessionKeys field'
  );

  const oldHostMap = join(
    '\t\tcandidateMatches: (id, path) => this.sessionPaths.get(id) === path || this.missingSessionPaths.has(id),',
    '\t\treadSessionHeader: (id) => this.readSessionHeader(id),',
    '\t\trememberSessionPath: (id, path) => {',
    '\t\t\tthis.sessionPaths.set(id, path);',
    '\t\t\tthis.missingSessionPaths.delete(id);',
    '\t\t\tthis.invalidSessionPaths.delete(id);',
    '\t\t}'
  );
  const newHostMap = join(
    '\t\tcandidateMatches: (id, record) => {',
    '\t\t\tconst axKey = axWorkspaceKey();',
    '\t\t\tif (axKey !== void 0 && record.key === axKey) return this.sessionKeys.get(id) === axKey;',
    '\t\t\treturn this.sessionPaths.get(id) === record.path || this.missingSessionPaths.has(id);',
    '\t\t},',
    '\t\treadSessionHeader: (id) => this.readSessionHeader(id),',
    '\t\trememberSessionPath: (id, path) => {',
    '\t\t\tthis.sessionPaths.set(id, path);',
    '\t\t\tthis.missingSessionPaths.delete(id);',
    '\t\t\tthis.invalidSessionPaths.delete(id);',
    '\t\t},',
    '\t\trememberSessionKey: (id, key) => {',
    '\t\t\tthis.sessionKeys.set(id, key);',
    '\t\t\tthis.missingSessionPaths.delete(id);',
    '\t\t\tthis.invalidSessionPaths.delete(id);',
    '\t\t}'
  );
  next = replaceOnce(next, oldHostMap, newHostMap, 'workspace host map');

  // 8. status: keyed workspace stays usable
  next = replaceOnce(
    next,
    '\tasync status() {\n\t\ttry {',
    '\tasync status() {\n\t\tif (this.record.key !== void 0) return "ok";\n\t\ttry {',
    'workspace status'
  );

  // 9. createCanonical key reuse/adoption + title + record field
  const oldCreate = join(
    '\tasync createCanonical(canonical, title, firstUse = false) {',
    '\t\tfor (const entity of this.entities.values()) if (entity.path === canonical) return entity;',
    '\t\tconst workspaceName = title ?? defaultWorkspaceTitle(canonical);'
  );
  const newCreate = join(
    '\tasync createCanonical(canonical, title, firstUse = false) {',
    '\t\tconst axKey = axWorkspaceKey();',
    '\t\tif (axKey !== void 0) {',
    '\t\t\tfor (const entity of this.entities.values()) if (entity.record.key === axKey) return entity;',
    '\t\t\tfor (const entity of this.entities.values()) if (entity.record.path === canonical) {',
    '\t\t\t\tawait entity.mutate((record) => ({ ...record, key: axKey }));',
    '\t\t\t\treturn entity;',
    '\t\t\t}',
    '\t\t} else {',
    '\t\t\tfor (const entity of this.entities.values()) if (entity.path === canonical) return entity;',
    '\t\t}',
    '\t\tconst workspaceName = title ?? (axKey === void 0 ? defaultWorkspaceTitle(canonical) : axKey);'
  );
  next = replaceOnce(next, oldCreate, newCreate, 'workspace createCanonical');

  next = replaceOnce(
    next,
    '\t\tconst record = {\n\t\t\tpath: canonical,\n\t\t\ttitle: workspaceName,\n\t\t\tsessionIds: [],',
    '\t\tconst record = {\n\t\t\tpath: canonical,\n\t\t\ttitle: workspaceName,\n\t\t\t...(axKey === void 0 ? {} : { key: axKey }),\n\t\t\tsessionIds: [],',
    'workspace record field'
  );

  // 10. bootstrap branch + keyed bootstrap method
  next = replaceOnce(
    next,
    '\tasync bootstrap(headers) {\n\t\tconst table = this.requireTable();',
    '\tasync bootstrap(headers) {\n\t\tconst axKey = axWorkspaceKey();\n\t\tif (axKey !== void 0) return this.bootstrapKeyed(headers, axKey);\n\t\tconst table = this.requireTable();',
    'workspace bootstrap branch'
  );
  next = replaceOnce(next, '\tvalidateStoredState(state) {', NEW_BOOTSTRAP_KEYED + '\tvalidateStoredState(state) {', 'workspace bootstrapKeyed');

  // 11. header index remembers the key
  next = replaceOnce(
    next,
    '\t\tthis.sessionPaths.delete(header.id);\n\t\tthis.missingSessionPaths.delete(header.id);',
    '\t\tthis.sessionPaths.delete(header.id);\n\t\tthis.sessionKeys.delete(header.id);\n\t\tthis.missingSessionPaths.delete(header.id);\n\t\tconst axKey = axWorkspaceKey();\n\t\tif (axKey !== void 0 && header.cwd !== void 0) this.sessionKeys.set(header.id, axKey);',
    'workspace header index'
  );

  // 12. clear key index with path index
  next = replaceOnce(
    next,
    '\t\tthis.headers.clear();\n\t\tthis.sessionPaths.clear();',
    '\t\tthis.headers.clear();\n\t\tthis.sessionPaths.clear();\n\t\tthis.sessionKeys.clear();',
    'workspace clear indexes'
  );

  // 13. filtered-candidate diagnostic gets the record
  next = replaceOnce(next, 'this.host.candidateMatches(sessionId, record.path)', 'this.host.candidateMatches(sessionId, record)', 'workspace filtered candidates');

  return next;
}

function verifyWorkspace(text) {
  return text.includes(MARKER) &&
    text.includes('function axWorkspaceKey()') &&
    text.includes('sessionKeys') &&
    text.includes('bootstrapKeyed') &&
    text.includes('candidateMatches: (id, record)') &&
    text.includes('rememberSessionKey') &&
    text.includes('get key()');
}

function verifyPersist(text) {
  return text.includes(MARKER) &&
    text.includes('function axWorkspaceKey()') &&
    text.includes('const source = axKey === void 0 ? cwd : `AX_WORKSPACE_KEY:${axKey}`;');
}

function patchFileAtomic(file, patchFn, verifyFn, label) {
  if (!fileExists(file)) throw new Error(label + ': missing ' + file);
  const raw = readText(file);
  const crlf = raw.includes('\r\n');
  let text = crlf ? raw.replace(/\r\n/g, '\n') : raw;
  if (text.includes(MARKER)) {
    if (!verifyFn(text)) throw new Error(label + ': marker present but verification failed');
    stats.already += 1;
    out('already patched ' + file);
    return;
  }
  if (checkOnly) {
    stats.failed += 1;
    failures.push(label + ': not patched ' + file);
    out('unpatched ' + file);
    return;
  }
  const patched = patchFn(text);
  if (!patched.includes(MARKER)) throw new Error(label + ': marker missing after patch');
  if (!verifyFn(patched)) throw new Error(label + ': verification failed after patch');
  const backup = file + '.axkey-v1.bak';
  if (!fs.existsSync(backup)) fs.copyFileSync(file, backup);
  writeAtomic(file, crlf ? patched.replace(/\n/g, '\r\n') : patched);
  stats.patched += 1;
  out('patched ' + file);
}

// ---------------------------------------------------------------------------
// target walkers
// ---------------------------------------------------------------------------
function patchDshTree(treeRoot, label) {
  if (!dirExists(treeRoot)) {
    stats.skipped += 1;
    out('skipped ' + label + ' (' + treeRoot + ' missing)');
    return;
  }
  const base = path.join(treeRoot, 'node_modules', '@deepseek-ai');
  const attachment = path.join(base, 'dsh-attachment-local', 'lib', 'index.js');
  const session = path.join(base, 'dsh-session-persistence-jsonl', 'lib', 'index.js');
  const worker = path.join(base, 'dsh-session-persistence-jsonl', 'lib', 'worker.cjs');
  const credentials = path.join(base, 'dsh-credentials-local', 'lib', 'index.js');
  const workspace = path.join(base, 'dsh-workspace', 'lib', 'index.js');

  try {
    patchOne(attachment, patchAttachment, verifyAttachment, 'axLinkOrCopy', label + ' attachment');
    patchOne(session, patchSessionIndex, verifySessionIndex, 'axLinkOrCopy', label + ' session index');
    patchOne(worker, patchWorker, verifyWorker, 'axLinkOrCopy', label + ' session worker');
    // credentials: two independent patches on one file
    patchOne(credentials, (text) => {
      let next = text;
      if (!next.includes('ax portable patch')) next = patchCredentialsThrow(next);
      if (!next.includes('axWriteDisabled')) next = patchCredentialsNoWrite(next);
      return next;
    }, verifyCredentials, 'axWriteDisabled', label + ' credentials');
    patchFileAtomic(workspace, patchWorkspace, verifyWorkspace, label + ' workspace');
    patchFileAtomic(session, patchPersist, verifyPersist, label + ' session persistence key');
  } catch (error) {
    fail(label + ': ' + error.message);
  }
}

function patchDsBot(dsBotRoot) {
  const label = 'ds-bot';
  if (!dirExists(dsBotRoot)) {
    stats.skipped += 1;
    out('skipped ' + label + ' (' + dsBotRoot + ' missing)');
    return;
  }
  const ledger = path.join(dsBotRoot, 'src', 'host', 'ledger.js');
  const homeLock = path.join(dsBotRoot, 'src', 'host', 'home-lock.js');
  try {
    patchOne(ledger, patchLedger, (text) => text.includes('EISDIR'), 'EISDIR', label + ' ledger');
    patchOne(homeLock, patchHomeLock, (text) => text.includes('EISDIR'), 'EISDIR', label + ' home-lock');
  } catch (error) {
    fail(label + ': ' + error.message);
  }
}

function revertWorkspace() {
  const targets = [];
  for (const treeRoot of [path.join(root, 'runtime', 'win-x64', 'dsh'), path.join(root, 'linux-x64', 'dsh')]) {
    if (!dirExists(treeRoot)) continue;
    const base = path.join(treeRoot, 'node_modules', '@deepseek-ai');
    targets.push(path.join(base, 'dsh-workspace', 'lib', 'index.js'));
    targets.push(path.join(base, 'dsh-session-persistence-jsonl', 'lib', 'index.js'));
  }
  for (const file of targets) {
    const backup = file + '.axkey-v1.bak';
    if (fs.existsSync(backup)) {
      writeAtomic(file, fs.readFileSync(backup));
      out('reverted ' + file);
    } else {
      out('no backup for ' + file);
    }
  }
}

// ---------------------------------------------------------------------------
// main
// ---------------------------------------------------------------------------
out('patches.mjs root=' + root + (checkOnly ? ' mode=check' : revert ? ' mode=revert' : ' mode=all'));

if (revert) {
  revertWorkspace();
  process.exit(0);
}

if (!checkOnly) {
  for (const [treeRoot, label] of [
    [path.join(root, 'runtime', 'win-x64', 'dsh'), 'windows-dsh'],
    [path.join(root, 'linux-x64', 'dsh'), 'linux-dsh'],
  ]) {
    patchDshTree(treeRoot, label);
  }
  patchDsBot(path.join(root, 'state', 'dsh', 'profiles', 'web', 'node_modules', 'ds-bot'));
} else {
  for (const [treeRoot, label] of [
    [path.join(root, 'runtime', 'win-x64', 'dsh'), 'windows-dsh'],
    [path.join(root, 'linux-x64', 'dsh'), 'linux-dsh'],
  ]) {
    patchDshTree(treeRoot, label);
  }
  patchDsBot(path.join(root, 'state', 'dsh', 'profiles', 'web', 'node_modules', 'ds-bot'));
}

out('summary patched=' + stats.patched + ' already=' + stats.already + ' skipped=' + stats.skipped + ' failed=' + stats.failed);
if (stats.failed > 0 || failures.length > 0) {
  process.exit(1);
}
process.exit(0);
