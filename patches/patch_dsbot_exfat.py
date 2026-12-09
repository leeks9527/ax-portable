#!/usr/bin/env python3
"""Patch DS Bot for exFAT (no hard links).

DS Bot 0.4.7 publishes its home/ledger locks with fs.linkSync(). exFAT has no
hard links (Windows returns EISDIR), so the lock claim fails. Add EISDIR to the
existing "link unsupported" fallbacks, which then use an exclusive write.

Usage:
  python patches/patch_dsbot_exfat.py <path-to-profile>/node_modules/ds-bot
"""
import sys
from pathlib import Path

if len(sys.argv) < 2:
    raise SystemExit("usage: patch_dsbot_exfat.py <ds-bot-package-dir>")
base = Path(sys.argv[1]) / "src" / "host"
ledger = base / "ledger.js"
home_lock = base / "home-lock.js"

if not ledger.is_file() or not home_lock.is_file():
    raise SystemExit(f"ds-bot sources not found under {base}")

text = ledger.read_text(encoding="utf-8")
old = "const LINK_UNSUPPORTED = new Set(['EXDEV', 'ENOTSUP', 'EOPNOTSUPP', 'ENOSYS', 'EPERM'])"
new = "const LINK_UNSUPPORTED = new Set(['EXDEV', 'ENOTSUP', 'EOPNOTSUPP', 'ENOSYS', 'EPERM', 'EISDIR'])"
if "EISDIR" not in text:
    assert old in text, "ledger anchor not found"
    text = text.replace(old, new, 1)
    ledger.write_text(text, encoding="utf-8")
    print("patched", ledger)
else:
    print("already patched", ledger)

text = home_lock.read_text(encoding="utf-8")
old = "if (linkError?.code !== 'ENOSYS' && linkError?.code !== 'EPERM' && linkError?.code !== 'EXDEV' && linkError?.code !== 'ENOTSUP') {"
new = "if (linkError?.code !== 'ENOSYS' && linkError?.code !== 'EPERM' && linkError?.code !== 'EXDEV' && linkError?.code !== 'ENOTSUP' && linkError?.code !== 'EISDIR') {"
if "EISDIR" not in text:
    assert old in text, "home-lock anchor not found"
    text = text.replace(old, new, 1)
    home_lock.write_text(text, encoding="utf-8")
    print("patched", home_lock)
else:
    print("already patched", home_lock)
