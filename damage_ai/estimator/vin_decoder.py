"""Privacy-preserving vehicle identification using NHTSA vPIC."""

import json
import re
from urllib.parse import quote
from urllib.request import urlopen


def mask_vin(value):
    vin = str(value or "").strip().upper()

    if re.fullmatch(r"[A-HJ-NPR-Z0-9]{17}", vin):
        return vin[:8] + "*" + vin[9:11]

    if re.fullmatch(r"[A-HJ-NPR-Z0-9]{8}\*[A-HJ-NPR-Z0-9]{2}", vin):
        return vin

    return None


def decode_vin(value):
    partial = mask_vin(value)

    if not partial:
        return None

    url = (
        "https://vpic.nhtsa.dot.gov/api/vehicles/"
        "DecodeVinValues/" + quote(partial, safe="*") +
        "?format=json"
    )

    try:
        with urlopen(url, timeout=5) as response:
            payload = json.loads(response.read().decode("utf-8"))

        result = payload["Results"][0]

        codes = {
            code.strip()
            for code in str(result.get("ErrorCode", "")).split(",")
        }

        if not codes or not codes.issubset({"0", "6"}):
            return None

        make = str(result.get("Make") or "").strip()
        model = str(result.get("Model") or "").strip()
        year = str(result.get("ModelYear") or "").strip()

        if not make or not model:
            return None

        return {
            "make": make,
            "model": model,
            "year": year if re.fullmatch(r"[0-9]{4}", year) else None,
            "source": "NHTSA_vPIC",
            "identification": "partial",
        }

    except Exception:
        return None
