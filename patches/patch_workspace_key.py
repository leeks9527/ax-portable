#!/usr/bin/env python3
"""Apply the AX_WORKSPACE_KEY patch to the staged DSH trees.

The patch makes session project directories and the durable workspace registry
group by an opt-in environment key (AX_WORKSPACE_KEY) instead of the absolute
cwd. Unset behaviour is unchanged.

Usage:
  python build/patch_workspace_key.py            # apply to both staged trees
  python build/patch_workspace_key.py --check    # report status only
  python build/patch_workspace_key.py --revert   # restore the pre-patch backup

Idempotent: files already carrying the marker are left untouched. The script
only edits the two installed copies below C:, never D:.
"""
from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

BASE = Path(__file__).resolve().parent.parent / "build"
MARKER = "AX_WORKSPACE_KEY_PATCH_V1"

TREES = ("dsh-stage", "dsh-stage-linux")
WORKSPACE_REL = Path("node_modules/@deepseek-ai/dsh-workspace/lib/index.js")
PERSIST_REL = Path("node_modules/@deepseek-ai/dsh-session-persistence-jsonl/lib/index.js")


def tab_lines(*lines: str) -> str:
    return "\n".join(lines)


# ---------------------------------------------------------------------------
# dsh-session-persistence-jsonl: one project directory per key
# ---------------------------------------------------------------------------
PERSIST_HELPER = """/**
 * AX_WORKSPACE_KEY_PATCH_V1: opt-in project grouping shared by every cwd.
 * Unset (or blank) keeps the historical per-absolute-path encoding.
 */
function axWorkspaceKey() {
	const value = typeof process === "undefined" ? void 0 : process.env.AX_WORKSPACE_KEY;
	if (typeof value !== "string") return void 0;
	const key = value.trim();
	return key.length > 0 ? key : void 0;
}
"""


def patch_persist(text: str) -> str:
    old = (
        "function projectKey(cwd) {\n"
        '\tif (cwd.length === 0) throw new Error("cannot encode an empty project path");'
    )
    new = (
        PERSIST_HELPER
        + "function projectKey(cwd) {\n"
        + "\tconst axKey = axWorkspaceKey();\n"
        + '\tconst source = axKey === void 0 ? cwd : `AX_WORKSPACE_KEY:${axKey}`;\n'
        + '\tif (source.length === 0) throw new Error("cannot encode an empty project path");'
    )
    text, n = re.subn(re.escape(old), lambda m: new, text, count=1)
    if n != 1:
        raise SystemExit("persist anchor #1 (projectKey head) not found exactly once")

    old_loop = "\tfor (let i = 0; i < cwd.length; i++) {\n\t\tconst code = cwd.charCodeAt(i);"
    new_loop = "\tfor (let i = 0; i < source.length; i++) {\n\t\tconst code = source.charCodeAt(i);"
    text, n = re.subn(re.escape(old_loop), lambda m: new_loop, text, count=1)
    if n != 1:
        raise SystemExit("persist anchor #2 (projectKey loop) not found exactly once")
    return text


# ---------------------------------------------------------------------------
# dsh-workspace: durable key field + key-aware membership/creation/bootstrap
# ---------------------------------------------------------------------------
WORKSPACE_HELPER = """/**
 * AX_WORKSPACE_KEY_PATCH_V1: opt-in cross-platform workspace grouping.
 * Unset (or blank) keeps the historical canonical-path identity.
 */
function axWorkspaceKey() {
	const value = typeof process === "undefined" ? void 0 : process.env.AX_WORKSPACE_KEY;
	if (typeof value !== "string") return void 0;
	const key = value.trim();
	return key.length > 0 ? key : void 0;
}
"""

NEW_ATTACH = """\tasync attachSession(sessionId) {
\t\tif (!this.record.sessionIds.includes(sessionId)) {
\t\t\tconst header = await this.host.readSessionHeader(sessionId);
\t\t\tconst axKey = axWorkspaceKey();
\t\t\tif (axKey !== void 0 && this.record.key === axKey) {
\t\t\t\tthis.host.rememberSessionKey(sessionId, axKey);
\t\t\t} else {
\t\t\t\tif (header.cwd === void 0) throw new Error(`cannot attach session '${sessionId}' to workspace '${this.record.path}': its stored header carries no cwd to validate against`);
\t\t\t\tlet cwd;
\t\t\t\ttry {
\t\t\t\t\tcwd = await realpathNormalize(header.cwd);
\t\t\t\t} catch (error) {
\t\t\t\t\tthrow new Error(`cannot attach session '${sessionId}' to workspace '${this.record.path}': its cwd '${header.cwd}' does not resolve, so it cannot be validated`, { cause: error });
\t\t\t\t}
\t\t\t\tif (!(await stat(cwd)).isDirectory()) throw new Error(`cannot attach session '${sessionId}' to workspace '${this.record.path}': its cwd '${header.cwd}' is not a directory`);
\t\t\t\tif (cwd !== this.record.path) throw new Error(`cannot attach session '${sessionId}' to workspace '${this.record.path}': its cwd resolves to '${cwd}'`);
\t\t\t\tthis.host.rememberSessionPath(sessionId, cwd);
\t\t\t}
\t\t}
\t\tawait this.mutate((record) => record.sessionIds.includes(sessionId) ? record : {
\t\t\t...record,
\t\t\tsessionIds: [sessionId, ...record.sessionIds]
\t\t});
\t}
"""

NEW_RESOLVE = """\tasync resolveByPath(path) {
\t\tconst axKey = axWorkspaceKey();
\t\tif (axKey !== void 0) {
\t\t\tfor (const entity of this.entities.values()) if (entity.record.key === axKey) return entity;
\t\t\treturn void 0;
\t\t}
\t\tconst canonical = await realpathNormalize(path);
\t\tfor (const entity of this.entities.values()) if (entity.path === canonical) return entity;
\t}
"""

NEW_BOOTSTRAP_KEYED = """\t/**
\t* AX_WORKSPACE_KEY_PATCH_V1 bootstrap: one durable workspace for the key.
\t* Existing unkeyed records for the chosen path are adopted in place.
\t*/
\tasync bootstrapKeyed(headers, axKey) {
\t\tconst table = this.requireTable();
\t\tconst state = this.requireState();
\t\tconst candidates = headers.filter((header) => header.cwd !== void 0);
\t\tconst sessionIds = [...new Set(candidates.map((header) => header.id))];
\t\tlet path;
\t\tfor (const header of candidates) {
\t\t\tconst resolved = this.sessionPaths.get(header.id);
\t\t\tif (resolved !== void 0) {
\t\t\t\tpath = resolved;
\t\t\t\tbreak;
\t\t\t}
\t\t}
\t\tif (path === void 0) for (const header of candidates) if (typeof header.cwd === "string" && header.cwd.length > 0) {
\t\t\tpath = header.cwd;
\t\t\tbreak;
\t\t}
\t\tif (path === void 0) path = process.cwd();
\t\tlet id;
\t\tfor (const [recordId, record] of table.entries()) if (record.key === axKey) id = recordId;
\t\tif (id === void 0) for (const [recordId, record] of table.entries()) if (record.path === path) {
\t\t\tid = recordId;
\t\t\tawait table.update(id, (record) => ({ ...record, key: axKey }));
\t\t\tbreak;
\t\t}
\t\tif (id === void 0 && sessionIds.length > 0) {
\t\t\tid = WorkspaceId(randomUUID());
\t\t\tconst createdAt = new Date(Math.max(...candidates.map((header) => header.createdAt))).toISOString();
\t\t\tawait table.put(id, {
\t\t\t\tpath,
\t\t\t\ttitle: axKey,
\t\t\t\tkey: axKey,
\t\t\t\tsessionIds,
\t\t\t\tcreatedAt,
\t\t\t\tupdatedAt: createdAt
\t\t\t});
\t\t}
\t\tif (id !== void 0) {
\t\t\tconst current = table.get(id);
\t\t\tconst merged = [...new Set([...sessionIds, ...current.sessionIds])];
\t\t\tif (merged.length !== current.sessionIds.length) await table.update(id, (record) => ({
\t\t\t\t...record,
\t\t\t\tsessionIds: merged,
\t\t\t\tupdatedAt: (/* @__PURE__ */ new Date()).toISOString()
\t\t\t}));
\t\t}
\t\tconst workspaceIds = id === void 0 || state.workspaceIds.includes(id) ? state.workspaceIds : [id, ...state.workspaceIds];
\t\tawait this.setState({
\t\t\tinitialized: true,
\t\t\tworkspaceIds,
\t\t\tarchivedSessionIds: state.archivedSessionIds,
\t\t\tpinnedSessionIds: state.pinnedSessionIds
\t\t});
\t}
"""


def patch_workspace(text: str) -> str:
    # 1. helper
    anchor = "//#endregion\n//#region lib/types/entity.js"
    text, n = re.subn(re.escape(anchor), lambda m: WORKSPACE_HELPER + anchor, text, count=1)
    if n != 1:
        raise SystemExit("workspace anchor #1 (helper) not found exactly once")

    # 2. record schema
    old = "\tpath: z.string(),\n\ttitle: z.string(),\n\tsessionIds: z.array(sessionId),"
    new = "\tpath: z.string(),\n\ttitle: z.string(),\n\tkey: z.string().optional(),\n\tsessionIds: z.array(sessionId),"
    text, n = re.subn(re.escape(old), lambda m: new, text, count=1)
    if n != 1:
        raise SystemExit("workspace anchor #2 (schema) not found exactly once")

    # 3. entity key getter
    old = "\tget title() {\n\t\treturn this.record.title;\n\t}"
    new = old + "\n\tget key() {\n\t\treturn this.record.key;\n\t}"
    text, n = re.subn(re.escape(old), lambda m: new, text, count=1)
    if n != 1:
        raise SystemExit("workspace anchor #3 (entity getter) not found exactly once")

    # 4. membership calls now receive the record, not just its path
    text, n = re.subn(
        re.escape("this.host.candidateMatches(id, this.record.path)"),
        lambda m: "this.host.candidateMatches(id, this.record)",
        text,
        count=1,
    )
    if n != 1:
        raise SystemExit("workspace anchor #4a (sessionIds) not found exactly once")
    text, n = re.subn(
        re.escape("this.host.candidateMatches(id, changed.path)"),
        lambda m: "this.host.candidateMatches(id, changed)",
        text,
        count=1,
    )
    if n != 1:
        raise SystemExit("workspace anchor #4b (mutate) not found exactly once")

    # 5. attachSession
    text, n = re.subn(
        r"\tasync attachSession\(sessionId\) \{.*?\n\t\}\n(?=\tasync insertSessionBefore\()",
        lambda m: NEW_ATTACH,
        text,
        count=1,
        flags=re.S,
    )
    if n != 1:
        raise SystemExit("workspace anchor #5 (attachSession) not found exactly once")

    # 6. resolveByPath
    text, n = re.subn(
        r"\tasync resolveByPath\(path\) \{.*?\n\t\}\n(?=\tasync createCanonical\()",
        lambda m: NEW_RESOLVE,
        text,
        count=1,
        flags=re.S,
    )
    if n != 1:
        raise SystemExit("workspace anchor #6 (resolveByPath) not found exactly once")

    # 7. host map: add sessionKeys + key-aware candidateMatches
    old = (
        "\tsessionPaths = /* @__PURE__ */ new Map();\n"
        "\tmissingSessionPaths = /* @__PURE__ */ new Set();"
    )
    new = (
        "\tsessionPaths = /* @__PURE__ */ new Map();\n"
        "\tsessionKeys = /* @__PURE__ */ new Map();\n"
        "\tmissingSessionPaths = /* @__PURE__ */ new Set();"
    )
    text, n = re.subn(re.escape(old), lambda m: new, text, count=1)
    if n != 1:
        raise SystemExit("workspace anchor #7a (sessionKeys field) not found exactly once")

    old = (
        "\t\tcandidateMatches: (id, path) => this.sessionPaths.get(id) === path || this.missingSessionPaths.has(id),\n"
        "\t\treadSessionHeader: (id) => this.readSessionHeader(id),\n"
        "\t\trememberSessionPath: (id, path) => {\n"
        "\t\t\tthis.sessionPaths.set(id, path);\n"
        "\t\t\tthis.missingSessionPaths.delete(id);\n"
        "\t\t\tthis.invalidSessionPaths.delete(id);\n"
        "\t\t}"
    )
    new = (
        "\t\tcandidateMatches: (id, record) => {\n"
        "\t\t\tconst axKey = axWorkspaceKey();\n"
        "\t\t\tif (axKey !== void 0 && record.key === axKey) return this.sessionKeys.get(id) === axKey;\n"
        "\t\t\treturn this.sessionPaths.get(id) === record.path || this.missingSessionPaths.has(id);\n"
        "\t\t},\n"
        "\t\treadSessionHeader: (id) => this.readSessionHeader(id),\n"
        "\t\trememberSessionPath: (id, path) => {\n"
        "\t\t\tthis.sessionPaths.set(id, path);\n"
        "\t\t\tthis.missingSessionPaths.delete(id);\n"
        "\t\t\tthis.invalidSessionPaths.delete(id);\n"
        "\t\t},\n"
        "\t\trememberSessionKey: (id, key) => {\n"
        "\t\t\tthis.sessionKeys.set(id, key);\n"
        "\t\t\tthis.missingSessionPaths.delete(id);\n"
        "\t\t\tthis.invalidSessionPaths.delete(id);\n"
        "\t\t}"
    )
    text, n = re.subn(re.escape(old), lambda m: new, text, count=1)
    if n != 1:
        raise SystemExit("workspace anchor #7b (host map) not found exactly once")

    # 8. status: keyed workspace stays usable when the first host path is absent
    old = "\tasync status() {\n\t\ttry {"
    new = '\tasync status() {\n\t\tif (this.record.key !== void 0) return "ok";\n\t\ttry {'
    text, n = re.subn(re.escape(old), lambda m: new, text, count=1)
    if n != 1:
        raise SystemExit("workspace anchor #8 (status) not found exactly once")

    # 9. createCanonical key reuse/adoption + title + record field
    old = (
        "\tasync createCanonical(canonical, title, firstUse = false) {\n"
        "\t\tfor (const entity of this.entities.values()) if (entity.path === canonical) return entity;\n"
        "\t\tconst workspaceName = title ?? defaultWorkspaceTitle(canonical);"
    )
    new = (
        "\tasync createCanonical(canonical, title, firstUse = false) {\n"
        "\t\tconst axKey = axWorkspaceKey();\n"
        "\t\tif (axKey !== void 0) {\n"
        "\t\t\tfor (const entity of this.entities.values()) if (entity.record.key === axKey) return entity;\n"
        "\t\t\tfor (const entity of this.entities.values()) if (entity.record.path === canonical) {\n"
        "\t\t\t\tawait entity.mutate((record) => ({ ...record, key: axKey }));\n"
        "\t\t\t\treturn entity;\n"
        "\t\t\t}\n"
        "\t\t} else {\n"
        "\t\t\tfor (const entity of this.entities.values()) if (entity.path === canonical) return entity;\n"
        "\t\t}\n"
        "\t\tconst workspaceName = title ?? (axKey === void 0 ? defaultWorkspaceTitle(canonical) : axKey);"
    )
    text, n = re.subn(re.escape(old), lambda m: new, text, count=1)
    if n != 1:
        raise SystemExit("workspace anchor #9a (createCanonical) not found exactly once")

    old = "\t\tconst record = {\n\t\t\tpath: canonical,\n\t\t\ttitle: workspaceName,\n\t\t\tsessionIds: [],"
    new = (
        "\t\tconst record = {\n"
        "\t\t\tpath: canonical,\n"
        "\t\t\ttitle: workspaceName,\n"
        "\t\t\t...(axKey === void 0 ? {} : { key: axKey }),\n"
        "\t\t\tsessionIds: [],"
    )
    text, n = re.subn(re.escape(old), lambda m: new, text, count=1)
    if n != 1:
        raise SystemExit("workspace anchor #9b (record) not found exactly once")

    # 10. bootstrap branch + keyed bootstrap method
    old = "\tasync bootstrap(headers) {\n\t\tconst table = this.requireTable();"
    new = (
        "\tasync bootstrap(headers) {\n"
        "\t\tconst axKey = axWorkspaceKey();\n"
        "\t\tif (axKey !== void 0) return this.bootstrapKeyed(headers, axKey);\n"
        "\t\tconst table = this.requireTable();"
    )
    text, n = re.subn(re.escape(old), lambda m: new, text, count=1)
    if n != 1:
        raise SystemExit("workspace anchor #10a (bootstrap branch) not found exactly once")

    anchor = "\tvalidateStoredState(state) {"
    text, n = re.subn(re.escape(anchor), lambda m: NEW_BOOTSTRAP_KEYED + m.group(0), text, count=1)
    if n != 1:
        raise SystemExit("workspace anchor #10b (bootstrapKeyed) not found exactly once")

    # 11. header index: remember the key for every cwd-bearing header
    old = (
        "\t\tthis.sessionPaths.delete(header.id);\n"
        "\t\tthis.missingSessionPaths.delete(header.id);"
    )
    new = (
        "\t\tthis.sessionPaths.delete(header.id);\n"
        "\t\tthis.sessionKeys.delete(header.id);\n"
        "\t\tthis.missingSessionPaths.delete(header.id);\n"
        "\t\tconst axKey = axWorkspaceKey();\n"
        "\t\tif (axKey !== void 0 && header.cwd !== void 0) this.sessionKeys.set(header.id, axKey);"
    )
    text, n = re.subn(re.escape(old), lambda m: new, text, count=1)
    if n != 1:
        raise SystemExit("workspace anchor #11 (indexHeader) not found exactly once")

    # 12. clear the key index with the path index
    old = "\t\tthis.headers.clear();\n\t\tthis.sessionPaths.clear();"
    new = "\t\tthis.headers.clear();\n\t\tthis.sessionPaths.clear();\n\t\tthis.sessionKeys.clear();"
    text, n = re.subn(re.escape(old), lambda m: new, text, count=1)
    if n != 1:
        raise SystemExit("workspace anchor #12 (replaceHeaderIndex) not found exactly once")

    # 13. filtered-candidate diagnostic gets the record too
    old = "this.host.candidateMatches(sessionId, record.path)"
    new = "this.host.candidateMatches(sessionId, record)"
    text, n = re.subn(re.escape(old), lambda m: new, text, count=1)
    if n != 1:
        raise SystemExit("workspace anchor #13 (reportFilteredCandidates) not found exactly once")

    return text


def write_atomic(path: Path, data: bytes) -> None:
    """Replace the target instead of writing through it.

    The staged trees are pnpm hardlinked to build/pnpm-store. Writing through the
    link would mutate the content-addressed store too; os.replace detaches this
    path so only this tree changes.
    """
    tmp = path.with_name(path.name + ".axkey-v1.tmp")
    tmp.write_bytes(data)
    os.replace(tmp, path)


def patch_file(path: Path, patch, *, check: bool) -> str:
    raw = path.read_bytes()
    text = raw.decode("utf-8")
    crlf = "\r\n" in text
    if crlf:
        text = text.replace("\r\n", "\n")
    if MARKER in text:
        return "already-patched"
    if check:
        return "unpatched"
    patched = patch(text)
    if MARKER not in patched:
        raise SystemExit(f"internal error: marker missing after patching {path}")
    if crlf:
        patched = patched.replace("\n", "\r\n")
    backup = path.with_suffix(path.suffix + ".axkey-v1.bak")
    if not backup.exists():
        shutil.copyfile(path, backup)
    if path.stat().st_nlink > 1:
        print(f"  [link] {path.name} is hardlinked ({path.stat().st_nlink} names); atomic replace will detach it")
    write_atomic(path, patched.encode("utf-8"))
    return "patched"


def check_syntax(path: Path) -> None:
    node = shutil.which("node")
    if node is None:
        print(f"  [skip] node not on PATH, no syntax check for {path.name}")
        return
    proc = subprocess.run([node, "--check", str(path)], capture_output=True, text=True)
    if proc.returncode != 0:
        raise SystemExit(f"syntax check failed for {path}:\n{proc.stderr}")


def targets() -> list[tuple[Path, object]]:
    out = []
    for tree in TREES:
        out.append((BASE / tree / WORKSPACE_REL, patch_workspace))
        out.append((BASE / tree / PERSIST_REL, patch_persist))
    return out


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--check", action="store_true", help="report status without writing")
    ap.add_argument("--revert", action="store_true", help="restore the .axkey-v1.bak originals")
    args = ap.parse_args()

    if args.revert:
        for path, _ in targets():
            backup = path.with_suffix(path.suffix + ".axkey-v1.bak")
            if backup.exists():
                write_atomic(path, backup.read_bytes())
                print(f"reverted {path}")
            else:
                print(f"no backup for {path}")
        return 0

    failed = False
    for path, patch in targets():
        if not path.is_file():
            print(f"MISSING {path}")
            failed = True
            continue
        try:
            status = patch_file(path, patch, check=args.check)
        except SystemExit as exc:
            print(f"FAIL {path}: {exc}")
            failed = True
            continue
        print(f"{status:15} {path}")
        if status == "patched":
            try:
                check_syntax(path)
            except SystemExit as exc:
                # Restore the backup when the edited file no longer parses.
                backup = path.with_suffix(path.suffix + ".axkey-v1.bak")
                if backup.exists():
                    shutil.copyfile(backup, path)
                print(str(exc))
                failed = True
    if failed:
        return 1
    if args.check:
        print("check complete (no files written)")
    return 0


if __name__ == "__main__":
    sys.exit(main())

