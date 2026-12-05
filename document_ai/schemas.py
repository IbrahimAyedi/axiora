DOCUMENT_TYPES = ("driving_license", "insurance", "vehicle_registration", "unknown")

FIELD_NAMES = (
    "fullName", "firstName", "lastName", "dateOfBirth", "birthPlace",
    "licenseNumber", "nationalId", "issueDate", "issuingCountry",
    "issuingAuthority", "expiryDate", "address", "category",
    "companyName", "companyCode", "contractNumber", "insuranceNumber",
    "attestationNumber", "intermediaryNumber", "classNumber",
    "insuredFullName", "insuredAddress", "startDate", "endDate", "issueTime",
    "issuePlace", "vehicleMake", "vehicleModelOrType", "vehicleSerialNumber",
    "vehicleRegistration", "fiscalPower", "engineCapacity", "usage",
    "contractType", "agency", "assistanceName", "assistancePhone",
    "assistanceWhatsapp", "remarks", "ownerName", "plateNumber", "vin",
    "registrationNumber", "brand", "model", "vehicleType", "registrationDate",
)

FIELDS_SCHEMA = {
    "type": "object",
    "properties": {name: {"type": ["string", "null"]} for name in FIELD_NAMES},
    "required": list(FIELD_NAMES),
    "additionalProperties": False,
}

MODEL_RESPONSE_SCHEMA = {
    "type": "object",
    "properties": {
        "document_type": {"type": "string", "enum": list(DOCUMENT_TYPES)},
        "fields": FIELDS_SCHEMA,
        "raw_visible_fields": {
            "type": "object",
            "additionalProperties": {"type": ["string", "null"]},
        },
        "confidence": {"type": "number", "minimum": 0, "maximum": 1},
        "image_truncated": {"type": "boolean"},
        "warnings": {"type": "array", "items": {"type": "string"}},
    },
    "required": ["document_type", "fields", "raw_visible_fields", "confidence", "image_truncated", "warnings"],
    "additionalProperties": False,
}

RESPONSE_FORMAT = {
    "type": "json_schema",
    "json_schema": {
        "name": "axiora_document_extraction",
        "strict": True,
        "schema": MODEL_RESPONSE_SCHEMA,
    },
}

DOCUMENT_FIELDS = {
    "driving_license": (
        "fullName", "firstName", "lastName", "dateOfBirth", "birthPlace",
        "licenseNumber", "nationalId", "issueDate", "issuingCountry",
        "issuingAuthority", "expiryDate", "address", "category",
    ),
    "insurance": (
        "companyName", "companyCode", "contractNumber", "insuranceNumber", "attestationNumber",
        "intermediaryNumber", "classNumber", "insuredFullName", "insuredAddress", "startDate",
        "endDate", "issueTime", "issuePlace", "vehicleMake",
        "vehicleModelOrType", "vehicleSerialNumber", "vehicleRegistration", "fiscalPower",
        "engineCapacity", "usage", "contractType", "agency", "assistanceName",
        "assistancePhone", "assistanceWhatsapp", "remarks",
    ),
    "vehicle_registration": (
        "ownerName", "plateNumber", "vin", "registrationNumber", "brand", "model",
        "vehicleType", "registrationDate",
    ),
}


def document_response_format(document_type):
    names = DOCUMENT_FIELDS.get(document_type)
    if names is None:
        return RESPONSE_FORMAT
    schema = {
        **MODEL_RESPONSE_SCHEMA,
        "properties": {
            **MODEL_RESPONSE_SCHEMA["properties"],
            "fields": {
                **FIELDS_SCHEMA,
                "properties": {name: FIELDS_SCHEMA["properties"][name] for name in names},
                "required": list(names),
            },
        },
    }
    return {
        "type": "json_schema",
        "json_schema": {"name": "axiora_" + document_type, "strict": True, "schema": schema},
    }

REQUIRED_FIELDS = {
    "driving_license": ("firstName", "lastName", "licenseNumber"),
    "insurance": ("companyName", "contractNumber", "startDate", "endDate"),
    "vehicle_registration": ("plateNumber", "brand", "model", "vin"),
}

ALIASES = {
    "permis": "driving_license",
    "driving_licence": "driving_license",
    "license": "driving_license",
    "assurance": "insurance",
    "carte_grise": "vehicle_registration",
    "vehicle": "vehicle_registration",
}
