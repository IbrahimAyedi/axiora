import re
import unicodedata


# AXIORA did not have a backend insurer master-data source. Keep the one
# canonical normalization table here so validation never invents an insurer
# from an intermediary or agency label.
_CANONICAL_INSURERS = {
    "AMI ASSURANCES": ("AMI", "AMI ASSURANCE", "AMI ASSURANCES"),
    "ASTREE": ("ASTREE", "ASTRÉE"),
    "ATTIJARI ASSURANCE": ("ATTIJARI", "ATTIJARI ASSURANCE"),
    "BH ASSURANCE": ("BH ASSURANCE", "BH ASSURANCES"),
    "BIAT ASSURANCES": ("BIAT ASSURANCE", "BIAT ASSURANCES"),
    "BNA ASSURANCES": ("BNA", "BNA ASSURANCE", "BNA ASSURANCES"),
    "CARTE ASSURANCES": ("CARTE", "CARTE ASSURANCE", "CARTE ASSURANCES"),
    "COMAR": ("COMAR",),
    "COTUNACE": ("COTUNACE",),
    "CTAMA": ("CTAMA",),
    "EL AMANA TAKAFUL": ("EL AMANA", "EL AMANA TAKAFUL", "AL AMANA TAKAFUL", "الأمانة تكافل"),
    "GAT": ("GAT", "GAT ASSURANCE", "GAT ASSURANCES"),
    "HAYETT": ("HAYETT", "HAYETT ASSURANCE"),
    "LLOYD ASSURANCES": ("LLOYD", "LLOYD ASSURANCE", "LLOYD ASSURANCES"),
    "MAGHREBIA": ("MAGHREBIA", "MAGHREBIA ASSURANCE", "المغاربية"),
    "STAR": ("STAR", "STAR ASSURANCE", "S T A R"),
    "TUNIS RE": ("TUNIS RE",),
    "ZITOUNA TAKAFUL": ("ZITOUNA", "ZITOUNA TAKAFUL", "الزيتونة تكافل"),
}


def _key(value):
    text = unicodedata.normalize("NFKD", str(value or ""))
    text = "".join(char for char in text if not unicodedata.combining(char))
    return re.sub(r"[^0-9A-Z\u0600-\u06ff]+", "", text.upper())


_ALIASES = {
    _key(alias): canonical
    for canonical, aliases in _CANONICAL_INSURERS.items()
    for alias in (canonical,) + aliases
}


def _distance(left, right):
    if left == right:
        return 0
    if not left:
        return len(right)
    previous = list(range(len(right) + 1))
    for row, left_char in enumerate(left, start=1):
        current = [row]
        for column, right_char in enumerate(right, start=1):
            current.append(min(
                current[-1] + 1,
                previous[column] + 1,
                previous[column - 1] + (left_char != right_char),
            ))
        previous = current
    return previous[-1]


def canonical_insurer(value):
    """Return a confident canonical insurer match, otherwise None."""
    candidate = _key(value)
    if not candidate:
        return None
    exact = _ALIASES.get(candidate)
    if exact:
        return exact
    # Never fuzzy-match short acronyms. For longer names, accept only one
    # unique close OCR variant (for example CATAMA -> CTAMA).
    if len(candidate) < 5:
        return None
    allowed = 1 if len(candidate) < 10 else 2
    ranked = sorted(
        (_distance(candidate, alias), canonical, alias)
        for alias, canonical in _ALIASES.items()
        if abs(len(alias) - len(candidate)) <= allowed
    )
    if not ranked or ranked[0][0] > allowed:
        return None
    best_distance = ranked[0][0]
    best_names = {canonical for distance, canonical, _ in ranked if distance == best_distance}
    return best_names.pop() if len(best_names) == 1 else None


def normalize_insurance_fields(fields, raw_visible_fields=None):
    raw_visible_fields = raw_visible_fields or {}
    warnings = []
    raw_company = fields.get("companyName")
    canonical = canonical_insurer(raw_company)
    intermediary_values = {
        _key(fields.get("intermediaryNumber")),
        _key(fields.get("agency")),
    } - {""}
    company_key = _key(raw_company)
    intermediary_like = bool(
        company_key and canonical is None and (
            company_key in intermediary_values
            or re.search(r"INTERMEDIAIRE|AGENCE|COURTIER|BROKER", str(raw_company), re.I)
        )
    )
    if intermediary_like:
        fields["companyName"] = None
        warnings.append("insurer_confused_with_intermediary")
    elif canonical:
        fields["companyName"] = canonical
    elif raw_company:
        warnings.append("unrecognized_insurance_company")

    if not fields.get("insuredFullName"):
        fields["insuredFullName"] = _insured_name_fallback(fields, raw_visible_fields)
    return {
        "raw": raw_company,
        "canonical": canonical,
        "review_required": bool(raw_company and not canonical) or intermediary_like,
    }, warnings


def _insured_name_fallback(fields, raw_visible_fields):
    if fields.get("fullName"):
        return fields["fullName"]
    preferred_keys = (
        "INSUREDFULLNAME", "INSUREDNAME", "POLICYHOLDERNAME", "SUBSCRIBERNAME",
        "NOMSOUSCRIPTEUR", "NOMETPRENOM", "NOMPRENOMRAISONSOCIALE",
        "ASSURE", "PARTICIPANT", "SOCIETAIRE",
    )
    for key, value in raw_visible_fields.items():
        normalized_key = _key(key)
        cleaned = str(value or "").strip()
        if cleaned and any(label in normalized_key for label in preferred_keys):
            return cleaned
    return None
