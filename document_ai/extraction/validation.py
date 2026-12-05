import re
from datetime import datetime
from jsonschema import ValidationError, validate

from schemas import ALIASES, MODEL_RESPONSE_SCHEMA, REQUIRED_FIELDS
from extraction.insurance_normalization import normalize_insurance_fields


DATE_FIELDS = {"dateOfBirth", "issueDate", "expiryDate", "startDate", "endDate", "registrationDate"}


def canonical_type(value):
    value = (value or "").strip().lower()
    return ALIASES.get(value, value)


def _clean(value):
    if value is None:
        return None
    text = str(value).strip()
    return None if not text or text.lower() in {"null", "unknown", "n/a"} else text

def _compact_identifier(value):
    return re.sub(r"[^0-9]", "", value or "")


def _looks_like_compact_date(value):
    if not re.fullmatch(r"\d{8}", value or ""):
        return False
    for fmt in ("%d%m%Y", "%Y%m%d"):
        try:
            datetime.strptime(value, fmt)
            return True
        except ValueError:
            pass
    return False


def _normalize_national_id(value):
    compact = _compact_identifier(value)
    if not re.fullmatch(r"\d{8}", compact) or _looks_like_compact_date(compact):
        return None
    return compact


def _strip_location_edge(name, location):
    if not name or not location:
        return name
    name_parts = name.split()
    location_parts = location.split()
    if len(name_parts) <= len(location_parts):
        return name
    folded_name = [part.casefold() for part in name_parts]
    folded_location = [part.casefold() for part in location_parts]
    if folded_name[-len(folded_location):] == folded_location:
        return " ".join(name_parts[:-len(location_parts)]) or None
    if folded_name[:len(folded_location)] == folded_location:
        return " ".join(name_parts[len(location_parts):]) or None
    return name


def _normalize_driver_fields(fields, warnings):
    birth_place = fields.get("birthPlace")
    for key in ("firstName", "lastName", "fullName"):
        cleaned = _strip_location_edge(fields.get(key), birth_place)
        if cleaned != fields.get(key):
            warnings.append("location_removed_from_name:%s" % key)
            fields[key] = cleaned

    raw_national_id = fields.get("nationalId")
    if raw_national_id:
        fields["nationalId"] = _normalize_national_id(raw_national_id)
        if fields["nationalId"] is None:
            warnings.append("malformed_national_id")

    license_number = fields.get("licenseNumber")
    license_compact = _compact_identifier(license_number)
    national_id = fields.get("nationalId")
    # Length alone does not identify a CIN: a licence number may also have
    # eight digits. Reject only a collision with the extracted national ID.
    if license_number and national_id and license_compact == national_id:
        fields["licenseNumber"] = None
        warnings.append("license_number_confused_with_national_id")

    fields["fullName"] = (
        " ".join(filter(None, (fields.get("firstName"), fields.get("lastName"))))
        or fields.get("fullName")
        or None
    )



def validate_and_normalize(result, expected_type=None, required_fields=None):
    try:
        validate(result, MODEL_RESPONSE_SCHEMA)
    except ValidationError as exc:
        raise ValueError("Model response failed schema validation.") from exc
    detected = canonical_type(result["document_type"])
    expected = canonical_type(expected_type)
    fields = {key: _clean(value) for key, value in result["fields"].items()}
    warnings = [str(item).strip() for item in result.get("warnings", []) if str(item).strip()]
    insurance_company = None
    # Map semantically equivalent fields into the current AXIORA document model.
    if detected == "vehicle_registration":
        fields["plateNumber"] = fields.get("plateNumber") or fields.get("vehicleRegistration")
        fields["brand"] = fields.get("brand") or fields.get("vehicleMake")
        fields["model"] = fields.get("model") or fields.get("vehicleModelOrType")
        fields["vin"] = fields.get("vin") or fields.get("vehicleSerialNumber")
    elif detected == "insurance":
        fields["contractNumber"] = fields.get("contractNumber") or fields.get("insuranceNumber")
        fields["insuranceNumber"] = fields.get("insuranceNumber") or fields.get("contractNumber")
        insurance_company, insurance_warnings = normalize_insurance_fields(
            fields, result.get("raw_visible_fields", {})
        )
        warnings.extend(insurance_warnings)
    elif detected == "driving_license":
        _normalize_driver_fields(fields, warnings)
    for name in DATE_FIELDS:
        value = fields.get(name)
        if value:
            fields[name] = _normalized_date(value)
            if fields[name] is None:
                warnings.append("invalid_date:%s" % name)
    vin = fields.get("vin") or fields.get("vehicleSerialNumber")
    if vin and not re.fullmatch(r"[A-HJ-NPR-Z0-9]{17}", vin.upper()):
        warnings.append("malformed_vin")
    if result.get("image_truncated"):
        warnings.append("image_truncated")
    required_fields = REQUIRED_FIELDS if required_fields is None else required_fields
    for required in required_fields.get(detected, ()):
        if not fields.get(required):
            warnings.append("missing_required:%s" % required)
    mismatch = bool(expected and expected != "unknown" and detected != expected)
    if mismatch:
        warnings.append("document_type_mismatch:%s:%s" % (expected, detected))
    if detected == "unknown":
        warnings.append("unknown_document_type")
    warnings = list(dict.fromkeys(warnings))
    normalized = {
        "document_type": detected,
        "fields": fields,
        "raw_visible_fields": result.get("raw_visible_fields", {}),
        "confidence": float(result.get("confidence", 0)),
        "review_required": bool(warnings),
        "warnings": warnings,
        "type_mismatch": mismatch,
    }
    if insurance_company is not None:
        normalized["insurance_company"] = insurance_company
    return normalized


def _normalized_date(value):
    for fmt in ("%Y-%m-%d", "%d/%m/%Y", "%d-%m-%Y", "%d.%m.%Y"):
        try:
            return datetime.strptime(value, fmt).date().isoformat()
        except ValueError:
            pass
    return None
