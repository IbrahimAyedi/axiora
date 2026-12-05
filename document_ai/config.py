import os
from pathlib import Path


SERVICE_ROOT = Path(__file__).resolve().parent
DEFAULT_MODEL = "nvidia/nemotron-3.5-super-vl:free"


def load_env(path=None):
    target = Path(path or SERVICE_ROOT / ".env")
    if not target.is_file():
        return
    for raw in target.read_text(encoding="utf-8-sig").splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        key, value = key.strip(), value.strip().strip('"').strip("'")
        if key and key not in os.environ:
            os.environ[key] = value


def env_int(name, default):
    try:
        return int(os.getenv(name, str(default)))
    except (TypeError, ValueError):
        return default


def env_bool(name, default=False):
    raw = os.getenv(name)
    if raw is None:
        return default
    return raw.strip().lower() in {"1", "true", "yes", "on"}
