"""Repair CRLF in checkout shell files and print a newline-free count."""

import os
import sys
import tempfile
from pathlib import Path

root_only = sys.argv[1:] == ["--top-level"]
repaired = 0
restarted = os.environ.get("_SPP_CRLF_RESTART") == "1"
for directory, subdirs, files in os.walk("."):
    subdirs[:] = [] if root_only else [name for name in subdirs if name not in {".git", "node_modules"}]
    for name in files:
        path = Path(directory, name)
        if path.suffix != ".sh" or path.is_symlink() or not path.is_file():
            continue
        original = path.read_bytes()
        normalized = original.replace(b"\r\n", b"\n")
        if normalized == original:
            continue
        if restarted:
            raise SystemExit(f"ERROR: CRLF remains after restart: {path}")
        with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as output:
            temporary = Path(output.name)
            try:
                output.write(normalized)
                output.close()
                temporary.chmod(path.stat().st_mode)
                temporary.replace(path)
            finally:
                temporary.unlink(missing_ok=True)
        repaired += 1
print(repaired, end="")
