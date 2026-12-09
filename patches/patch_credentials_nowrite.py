# -*- coding: utf-8 -*-
"""Disable credentials persistence in dsh-credentials-local.

The portable disk must never hold API keys in plaintext. The provider keeps
credentials in memory for the running process; env injection is the only
supported way to supply them across restarts.
"""
import sys
from pathlib import Path

for root in sys.argv[1:]:
    path = Path(root) / "node_modules/@deepseek-ai/dsh-credentials-local/lib/index.js"
    text = path.read_text(encoding="utf-8")
    if "axWriteDisabled" in text:
        print("already patched:", path)
        continue
    anchor = 'import { withFileLock, writeFileAtomic } from "@deepseek-ai/dsh-atomic-write";'
    assert anchor in text, "anchor not found"
    helper = (
        anchor
        + "\n"
        + "async function axWriteDisabled() {\n"
        + "\t// ax portable policy: never persist credentials to the disk.\n"
        + "}\n"
    )
    text = text.replace(anchor, helper, 1)
    count = text.count("await writeFileAtomic(")
    text = text.replace("await writeFileAtomic(", "await axWriteDisabled(")
    path.write_text(text, encoding="utf-8")
    print(f"patched {path} ({count} writes disabled)")
