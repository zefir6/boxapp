#!/usr/bin/env python3
"""Checks the texts in appstore/listing.md against App Store Connect's length limits."""
import pathlib, re, sys
text = (pathlib.Path(__file__).resolve().parent.parent / "appstore/listing.md").read_text()
failed = False
for title, limit, body in re.findall(r"^## (.+?) \((\d+)\)\n(.*?)(?=^## |\Z)", text, re.M | re.S):
    size = len(body.strip().encode() if title == "Keywords" else body.strip())
    failed |= size > int(limit)
    print(f"{'TOO LONG' if size > int(limit) else 'ok':8} {title}: {size} of {limit}")
sys.exit(failed)
