"""Load private backend .env values without executing shell expressions."""

import os
import re
from pathlib import Path


def load_backend_env(path=None, environ=None):
    """Read project-local configuration; explicit process variables take priority.

    Paths are relative to this module, not the caller's working directory.
    Values are never logged, interpolated, or evaluated as commands.
    """
    target = Path(path) if path is not None else Path(__file__).resolve().parent / ".env"
    environment = os.environ if environ is None else environ
    if not target.is_file():
        return
    for raw in target.read_text(encoding="utf-8-sig").splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("export "):
            line = line[7:].lstrip()
        key, separator, value = line.partition("=")
        key, value = key.strip(), value.strip()
        if not separator or not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", key):
            continue
        if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
            value = value[1:-1]
        environment.setdefault(key, value)
