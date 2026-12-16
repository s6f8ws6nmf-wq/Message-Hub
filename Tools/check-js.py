#!/usr/bin/env python3
"""Vytiahne JavaScript zo WebScripts.swift a skontroluje syntax cez `node --check`."""
import re, subprocess, sys, tempfile, os
src = open(os.path.join(os.path.dirname(__file__), "..", "Sources/MessageHub/WebScripts.swift"), encoding="utf-8").read()
blocks = re.findall(r'#"""\n(.*?)\n\s*"""#', src, re.S)
ok = True
for i, b in enumerate(blocks):
    with tempfile.NamedTemporaryFile("w", suffix=".js", delete=False) as f:
        f.write(b)
    r = subprocess.run(["node", "--check", f.name], capture_output=True, text=True)
    print(f"blok {i}: {'OK' if r.returncode == 0 else 'CHYBA'}")
    if r.returncode: ok = False; print(r.stderr)
    os.unlink(f.name)
sys.exit(0 if ok else 1)
