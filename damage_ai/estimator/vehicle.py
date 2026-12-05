import re

CANONICAL_VEHICLE_MAKES = {
    "MERCEDES": "Mercedes-Benz",
    "MERCEDES BENZ": "Mercedes-Benz",
    "ALFA ROMEO": "Alfa Romeo",
    "LAND ROVER": "Land Rover",
    "ROLLS ROYCE": "Rolls-Royce",
}

def normalize_vehicle_make(value):
    """Return a stable make key and collapse repeated OCR suffix tokens."""
    raw = str(value).strip() if value is not None else ""
    if not raw:
        return "Any"

    tokens = [token for token in re.sub(r"[^A-Z0-9]+", " ", raw.upper()).split() if token]
    deduplicated = []
    for token in tokens:
        if not deduplicated or deduplicated[-1] != token:
            deduplicated.append(token)

    key = " ".join(deduplicated)
    return CANONICAL_VEHICLE_MAKES.get(key, raw)
