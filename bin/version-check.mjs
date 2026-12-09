#!/usr/bin/env node
/**
 * version-check.mjs — compare local DSH_HOME versions with registry.npmjs.org.
 *
 * Packages: @deepseek-ai/dsh and ds-bot.
 * Local sources (read-only; nothing is written, DSH_HOME state is untouched):
 *   DSH:  $DSH_HOME/dsh-runtimes/<runtime>/runtime.json -> desktopVersion
 *         $DSH_HOME/profiles/<p>/node_modules/@deepseek-ai/{dsh,dsh-base}/package.json
 *         $DSH_VERSION (explicit override)
 *   ds-bot: $DSH_HOME/profiles/<p>/node_modules/ds-bot/package.json
 *           $DSH_HOME/profiles/<p>/package.json -> dependencies["ds-bot"]
 *
 * Usage:
 *   node bin/version-check.mjs                 # JSON, exit 0 even with updates
 *   node bin/version-check.mjs --text          # human-readable
 *   node bin/version-check.mjs --fail-on-update
 *   node bin/version-check.mjs --home <dir> --registry <url> --timeout 8000
 *
 * Offline / registry failure degrades silently: status "unknown", no stack
 * trace, exit 0 (unless --fail-on-update is given and an update is known).
 */
import { existsSync, readFileSync, readdirSync, statSync } from "node:fs";
import { homedir } from "node:os";
import { join, resolve } from "node:path";

const args = process.argv.slice(2);
const has = (flag) => args.includes(flag);
const argValue = (flag) => {
  const i = args.indexOf(flag);
  return i >= 0 ? args[i + 1] : undefined;
};

const home = argValue("--home") || process.env.DSH_HOME || join(homedir(), ".dsh");
const registry = (argValue("--registry") || "https://registry.npmjs.org").replace(/\/+$/, "");
const timeout = Number(argValue("--timeout") || 8000);
const asText = has("--text");
const failOnUpdate = has("--fail-on-update");

const packages = [
  { name: "@deepseek-ai/dsh", label: "DSH" },
  { name: "ds-bot", label: "ds-bot" },
];

function readJson(path) {
  try { return JSON.parse(readFileSync(path, "utf8")); } catch { return null; }
}

function dirs(path) {
  try {
    return readdirSync(path).filter((name) => {
      try { return statSync(join(path, name)).isDirectory(); } catch { return false; }
    });
  } catch { return []; }
}

function semverParse(value) {
  if (typeof value !== "string") return null;
  const match = /^v?(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?$/.exec(value.trim());
  if (!match) return null;
  return {
    major: Number(match[1]),
    minor: Number(match[2]),
    patch: Number(match[3]),
    prerelease: match[4] ? match[4].split(".") : [],
  };
}

/** Compare parsed versions: <0 local older, 0 equal, >0 local newer. */
function semverCompare(left, right) {
  for (const field of ["major", "minor", "patch"]) {
    if (left[field] !== right[field]) return left[field] - right[field];
  }
  if (left.prerelease.length === 0 && right.prerelease.length === 0) return 0;
  if (left.prerelease.length === 0) return 1;
  if (right.prerelease.length === 0) return -1;
  const length = Math.max(left.prerelease.length, right.prerelease.length);
  for (let i = 0; i < length; i++) {
    const a = left.prerelease[i];
    const b = right.prerelease[i];
    if (a === undefined) return -1;
    if (b === undefined) return 1;
    const aNumber = /^\d+$/.test(a);
    const bNumber = /^\d+$/.test(b);
    if (aNumber && bNumber) {
      if (Number(a) !== Number(b)) return Number(a) - Number(b);
    } else if (aNumber !== bNumber) {
      return aNumber ? -1 : 1;
    } else if (a !== b) {
      return a < b ? -1 : 1;
    }
  }
  return 0;
}

function highestVersion(versions) {
  let best = null;
  for (const value of versions) {
    if (typeof value !== "string") continue;
    const parsed = semverParse(value);
    if (parsed === null) continue;
    if (best === null || semverCompare(parsed, best.parsed) > 0) best = { value, parsed };
  }
  return best?.value ?? null;
}

function localDshVersion() {
  if (typeof process.env.DSH_VERSION === "string" && process.env.DSH_VERSION.trim() !== "") {
    return { version: process.env.DSH_VERSION.trim(), source: "DSH_VERSION" };
  }
  const runtimeVersions = [];
  for (const name of dirs(join(home, "dsh-runtimes"))) {
    const runtime = readJson(join(home, "dsh-runtimes", name, "runtime.json"));
    if (runtime?.desktopVersion) runtimeVersions.push(runtime.desktopVersion);
  }
  if (runtimeVersions.length > 0) {
    return { version: highestVersion(runtimeVersions), source: "dsh-runtimes/runtime.json" };
  }
  const manifests = [];
  for (const profile of dirs(join(home, "profiles"))) {
    for (const packageName of ["dsh", "dsh-base"]) {
      const manifest = readJson(join(home, "profiles", profile, "node_modules", "@deepseek-ai", packageName, "package.json"));
      if (manifest?.version) manifests.push(manifest.version);
    }
  }
  // ax portable layout: <root>/runtime/<platform>/dsh and <root>/<linux|darwin>-*/dsh
  const portable = [];
  for (const root of [resolve(home, "..", ".."), resolve(home, "..")]) {
    for (const platform of dirs(join(root, "runtime"))) {
      const manifest = readJson(join(root, "runtime", platform, "dsh", "node_modules", "@deepseek-ai", "dsh", "package.json"));
      if (manifest?.version) portable.push(manifest.version);
    }
    for (const platform of dirs(root)) {
      if (!/^(linux|darwin)-/.test(platform)) continue;
      const manifest = readJson(join(root, platform, "dsh", "node_modules", "@deepseek-ai", "dsh", "package.json"));
      if (manifest?.version) portable.push(manifest.version);
    }
  }
  if (portable.length > 0) {
    return { version: highestVersion(portable), source: "portable runtime manifest" };
  }
  return { version: highestVersion(manifests), source: manifests.length > 0 ? "profiles/.../package.json" : null };
}

function localDsBotVersion() {
  const versions = [];
  for (const profile of dirs(join(home, "profiles"))) {
    const manifest = readJson(join(home, "profiles", profile, "node_modules", "ds-bot", "package.json"));
    if (manifest?.version) versions.push(manifest.version);
    const profileManifest = readJson(join(home, "profiles", profile, "package.json"));
    const dependency = profileManifest?.dependencies?.["ds-bot"];
    if (typeof dependency === "string") versions.push(dependency);
  }
  const version = highestVersion(versions);
  return { version, source: version === null ? null : "profiles/.../ds-bot/package.json" };
}

async function latestFromRegistry(name) {
  const url = `${registry}/${encodeURIComponent(name)}/latest`;
  const response = await fetch(url, {
    headers: { accept: "application/json" },
    signal: AbortSignal.timeout(Number.isFinite(timeout) && timeout > 0 ? timeout : 8000),
  });
  if (!response.ok) throw new Error(`HTTP ${response.status}`);
  const body = await response.json();
  if (typeof body?.version !== "string") throw new Error("registry response has no version");
  return body.version;
}

function statusFor(local, latest) {
  if (local === null || latest === null) return "unknown";
  const parsedLocal = semverParse(local);
  const parsedLatest = semverParse(latest);
  if (parsedLocal === null || parsedLatest === null) return local === latest ? "current" : "unknown";
  const comparison = semverCompare(parsedLocal, parsedLatest);
  if (comparison === 0) return "current";
  return comparison < 0 ? "update" : "local-newer";
}

const messages = {
  update: "有更新",
  current: "已最新",
  "local-newer": "本地版本较新",
  unknown: "未知（离线或无法解析）",
};

const localSources = {
  "@deepseek-ai/dsh": localDshVersion(),
  "ds-bot": localDsBotVersion(),
};

const results = [];
let offline = false;
const reasons = [];

for (const entry of packages) {
  const local = localSources[entry.name]?.version ?? null;
  let latest = null;
  let error = null;
  try {
    latest = await latestFromRegistry(entry.name);
  } catch (caught) {
    offline = true;
    error = String(caught?.message ?? caught);
    reasons.push(`${entry.name}: ${error}`);
  }
  const status = error === null ? statusFor(local, latest) : "unknown";
  results.push({
    name: entry.name,
    label: entry.label,
    local,
    localSource: localSources[entry.name]?.source ?? null,
    latest,
    status,
    message: messages[status],
    ...(error === null ? {} : { error }),
  });
}

const report = {
  home,
  registry,
  offline,
  ...(offline ? { offlineReason: reasons.join("; ") } : {}),
  checkedAt: new Date().toISOString(),
  packages: results,
};

if (asText) {
  console.log(`DSH_HOME: ${home}`);
  for (const item of results) {
    console.log(`${item.label}: 本地 ${item.local ?? "未知"} / 最新 ${item.latest ?? "未知"} — ${item.message}`);
  }
  if (offline) console.log(`离线或 registry 不可达，已降级：${report.offlineReason}`);
} else {
  console.log(JSON.stringify(report, null, 2));
}

const hasUpdate = results.some((item) => item.status === "update");
process.exitCode = failOnUpdate && hasUpdate ? 2 : 0;
