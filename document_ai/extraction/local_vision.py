import base64
import json
import re
import unicodedata
from threading import Lock

import requests
from jsonschema import ValidationError, validate

from config import SERVICE_ROOT
from extraction.openrouter import ProviderError
from schemas import DOCUMENT_TYPES, FIELD_NAMES


LOCAL_MODEL = "qwen3-vl:4b-instruct"
LOCAL_ENGINE = "qwen3-vl-local-pilot"
LOCAL_CHAT_URL = "http://127.0.0.1:11434/api/chat"
_inference_lock = Lock()
_nullable_text = {"type": ["string", "null"]}
FIELDS = {
    "driving_license": (
        "firstName", "lastName", "licenseNumber", "nationalId", "dateOfBirth",
        "birthPlace", "issueDate", "expiryDate", "category",
    ),
    "vehicle_registration": ("plateNumber", "brand", "vehicleType", "vin"),
    "insurance": (
        "contractNumber", "attestationNumber", "companyName", "insuredFullName",
        "startDate", "endDate", "vehicleSerialNumber", "vehicleRegistration",
        "vehicleMake", "vehicleModelOrType",
    ),
}
IDENTIFIERS = {
    "driving_license": {
        "licenseNumber": "driving licence number, e.g. field 5 if that layout is used",
        "nationalId": "CIN / national identity number, e.g. field 4d if present",
    },
    "vehicle_registration": {
        "vin": "VIN, chassis number or vehicle serial number",
        "plateNumber": "vehicle registration plate",
    },
    "insurance": {
        "vehicleSerialNumber": "VIN, chassis number or N° Série in the vehicle section",
        "vehicleRegistration": "vehicle registration plate or N° Imm. in the vehicle section",
        "contractNumber": "insurance contract or policy number, separate from the certificate number",
    },
}
VIN_LABEL = re.compile(r"\b(?:vin|s[ée]rie|ch[âa]ssis|serial|الشاسيه|الهيكل)\b", re.IGNORECASE)


def _object(properties):
    return {
        "type": "object", "properties": properties, "required": list(properties),
        "additionalProperties": False,
    }


def _comparable(value):
    if not isinstance(value, str):
        return ""
    text = unicodedata.normalize("NFKC", value).upper()
    text = "".join(str(unicodedata.decimal(char, char)) for char in text)
    return re.sub(r"[\s./-]+", "", text)


def _valid_vin(value):
    return bool(re.fullmatch(r"(?=.*[A-HJ-NPR-Z])(?=.*[0-9])[A-HJ-NPR-Z0-9]{17}", value))


class LocalVisionClient:
    """Vision pilot. Fixed loopback endpoint and no automatic provider fallback."""

    def __init__(self, session=None):
        self.session = session or requests.Session()
        self.session.trust_env = False

    def _chat(self, image, prompt, schema):
        try:
            reply = self.session.post(
                LOCAL_CHAT_URL, json={
                    "model": LOCAL_MODEL, "format": schema, "stream": False,
                    "keep_alive": "2m", "options": {
                        "temperature": 0, "num_ctx": 4096, "num_predict": 1024,
                    },
                    "messages": [{"role": "user", "content": prompt, "images": [image]}],
                },
                timeout=(3, 78), allow_redirects=False,
            )
        except requests.Timeout as exc:
            raise ProviderError("LOCAL_VISION_TIMEOUT", "Local Vision timed out.", 504) from exc
        except requests.RequestException as exc:
            raise ProviderError("LOCAL_VISION_UNAVAILABLE", "Local Vision is unavailable.", 503) from exc
        if reply.status_code != 200:
            raise ProviderError("LOCAL_VISION_UNAVAILABLE", "Local Vision is unavailable.", 503)
        try:
            result = json.loads(reply.json()["message"]["content"])
            validate(result, schema)
            return result
        except (ValueError, TypeError, KeyError, ValidationError) as exc:
            raise ProviderError("INVALID_MODEL_RESPONSE", "Local Vision returned invalid data.", 502) from exc

    def extract(self, image, expected_type):
        if not _inference_lock.acquire(blocking=False):
            raise ProviderError("LOCAL_VISION_BUSY", "Local Vision is busy.", 429)
        try:
            return self._extract(image, expected_type)
        finally:
            _inference_lock.release()

    def _extract(self, image, expected_type):
        encoded = base64.b64encode(image).decode("ascii")
        fields = FIELDS[expected_type]
        first = self._chat(
            encoded,
            (SERVICE_ROOT / "prompts" / "system.txt").read_text(encoding="utf-8")
            + "\nReturn only keys of the schema. Read the entire document. The expected workflow is "
            + expected_type
            + ". A title رخصة سياقة or رخصة السياقة denotes a driving licence. "
            "شهادة تسجيل عربة denotes a vehicle registration certificate. شهادة تأمين denotes insurance. "
            "For vehicleType, use only the manufacturer's type and never a commercial model. "
            "Do not extract addresses. A missing VIN stays null, even when a plate, contract "
            "number or vehicle type is visible. An attestation number is not a contract number.",
            _object({
                "document_type": {"type": "string", "enum": list(DOCUMENT_TYPES)},
                "fields": _object({key: _nullable_text for key in fields}),
                "image_truncated": {"type": "boolean"},
            }),
        )
        warnings = []
        extracted = first["fields"]
        detected = first["document_type"]
        identifiers = IDENTIFIERS[expected_type]
        if detected == expected_type and any(extracted[key] for key in identifiers):
            # The verifier sees the original image and the field definitions only.
            verified = self._chat(
                encoded,
                "Find each listed identifier's printed label on this image. Read the value "
                "next to or beneath that label, in the same block. Return the printed label "
                "and exact value from the pixels. If you cannot point to both, return null "
                "for both. A field that is absent must stay null. Never supply an example "
                "or infer any digits. Labels can be French or Arabic.\n"
                + "\n".join(f"{key}: {meaning}" for key, meaning in identifiers.items()),
                _object({
                    key: _object({"label": _nullable_text, "value": _nullable_text})
                    for key in identifiers
                }),
            )
            for key, entry in verified.items():
                proposed = _comparable(extracted[key])
                if proposed and (
                    not (entry["label"] or "").strip()
                    or proposed != _comparable(entry["value"])
                    or (key in {"vin", "vehicleSerialNumber"} and
                        (not _valid_vin(proposed) or not VIN_LABEL.search(entry["label"] or "")))
                ):
                    extracted[key] = None
                    warnings.append(f"unverified_identifier:{key}")
                elif proposed and key in {"vin", "vehicleSerialNumber"}:
                    extracted[key] = proposed
        return {
            "document_type": detected,
            "fields": {**dict.fromkeys(FIELD_NAMES), **extracted},
            "raw_visible_fields": {},
            "image_truncated": first["image_truncated"],
            "confidence": 0,
            "warnings": warnings,
        }
