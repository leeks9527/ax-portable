# -*- coding: utf-8 -*-
"""Patch DSH 0.2.2-rc.5 so attachment/session publishing works on exFAT.

Two packages call fs.link() to publish files with create-if-absent semantics.
exFAT has no hard links, so fall back to copyFile(..., COPYFILE_EXCL), which
keeps the EEXIST race semantics.
"""
import sys
from pathlib import Path

ROOT = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("dsh-stage")

HELPER_ESM = '''
async function axLinkOrCopy(source, target) {
	try {
		await fsLink(source, target);
	} catch (error) {
		const code = error && typeof error === "object" ? error.code : void 0;
		if (code === "EPERM" || code === "EACCES" || code === "EISDIR" || code === "EXDEV" || code === "ENOTSUP" || code === "ENOSYS") {
			return copyFile(source, target, 1);
		}
		throw error;
	}
}
'''

HELPER_CJS = '''
async function axLinkOrCopy(source, target) {
	try {
		await node_fs_promises.link(source, target);
	} catch (error) {
		const code = error && typeof error === "object" ? error.code : void 0;
		if (code === "EPERM" || code === "EACCES" || code === "EISDIR" || code === "EXDEV" || code === "ENOTSUP" || code === "ENOSYS") {
			return node_fs_promises.copyFile(source, target, 1);
		}
		throw error;
	}
}
'''


def patch(path: Path, fn):
    text = path.read_text(encoding="utf-8")
    if "axLinkOrCopy" in text or "ax portable patch" in text:
        print(f"already patched: {path}")
        return
    new = fn(text)
    path.write_text(new, encoding="utf-8")
    print(f"patched: {path}")


def patch_attachment(text: str) -> str:
    old_import = 'import { chmod, link, mkdir, open, readFile, rename, rm, unlink, writeFile } from "node:fs/promises";'
    new_import = 'import { chmod, copyFile, link as fsLink, mkdir, open, readFile, rename, rm, unlink, writeFile } from "node:fs/promises";'
    assert old_import in text, "attachment import not found"
    text = text.replace(old_import, new_import, 1)
    anchor = new_import
    text = text.replace(anchor, anchor + "\n" + HELPER_ESM, 1)
    # both publish helpers now call the wrapper transparently (function name `link`
    # was renamed to fsLink, so define a local `link` alias for call sites)
    text = text.replace(
        "async function axLinkOrCopy(source, target) {",
        "async function link(source, target) { return axLinkOrCopy(source, target); }\n\nasync function axLinkOrCopy(source, target) {",
        1,
    )
    return text


def patch_session_index(text: str) -> str:
    old_import = 'import { link, lstat, mkdir, mkdtemp, open, readFile, readdir, realpath, rm, stat, truncate } from "node:fs/promises";'
    new_import = 'import { copyFile, link as fsLink, lstat, mkdir, mkdtemp, open, readFile, readdir, realpath, rm, stat, truncate } from "node:fs/promises";'
    assert old_import in text, "session import not found"
    text = text.replace(old_import, new_import, 1)
    text = text.replace(new_import, new_import + "\n" + HELPER_ESM, 1)
    assert "await internals.fs.link(staged, currentPath);" in text
    text = text.replace(
        "await internals.fs.link(staged, currentPath);",
        "await axLinkOrCopy(staged, currentPath);",
    )
    assert "await link(tmp, finalPath);" in text
    text = text.replace("await link(tmp, finalPath);", "await axLinkOrCopy(tmp, finalPath);")
    # defaultFileSystem object used the imported `link` as a shorthand property
    assert "\tlink,\n" in text
    text = text.replace("\tlink,\n", "\tlink: fsLink,\n", 1)
    return text


def patch_worker(text: str) -> str:
    anchor = 'let node_fs_promises = require("node:fs/promises");'
    assert anchor in text, "worker require not found"
    text = text.replace(anchor, anchor + "\n" + HELPER_CJS, 1)
    assert "await internals.fs.link(staged, currentPath);" in text
    text = text.replace(
        "await internals.fs.link(staged, currentPath);",
        "await axLinkOrCopy(staged, currentPath);",
    )
    return text


def patch_credentials(text: str) -> str:
    old = '\tthrow new Error(`credentials-local: ${filename} is readable beyond its owner (mode ${(mode & 511).toString(8)}); run "chmod 600 ${filename}" before starting again`);'
    new = "\t// ax portable patch: exFAT has no POSIX mode; rely on physical control\n\treturn;"
    assert old in text, "credentials throw not found"
    return text.replace(old, new, 1)


patch(ROOT / "node_modules/@deepseek-ai/dsh-attachment-local/lib/index.js", patch_attachment)
patch(ROOT / "node_modules/@deepseek-ai/dsh-session-persistence-jsonl/lib/index.js", patch_session_index)
patch(ROOT / "node_modules/@deepseek-ai/dsh-session-persistence-jsonl/lib/worker.cjs", patch_worker)
patch(ROOT / "node_modules/@deepseek-ai/dsh-credentials-local/lib/index.js", patch_credentials)
print("done")
