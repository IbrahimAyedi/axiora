import base64
import json
import os
import re

import requests
from jsonschema import ValidationError, validate

from config import SERVICE_ROOT, load_env
from schemas import FIELD_NAMES, document_response_format
from extraction.openrouter import ProviderError

load_env()

MODEL = "@cf/google/gemma-4-26b-a4b-it"


class CloudflareClient:

    def __init__(self, session=None):
        self.session = session or requests.Session()

    @property
    def model(self):
        return MODEL

    def extract(self, image, mime_type, expected_type=None):

        account = os.getenv("CLOUDFLARE_ACCOUNT_ID", "").strip()
        token = os.getenv("CLOUDFLARE_API_TOKEN", "").strip()

        if not re.fullmatch(r"[a-fA-F0-9]{32}", account) or not token:
            raise ProviderError(
                "CLOUDFLARE_NOT_CONFIGURED",
                "Document AI is not configured.",
                503,
                False,
            )

        endpoint = (
            "https://api.cloudflare.com/client/v4/accounts/"
            + account + "/ai/run/" + MODEL
        )

        response_format = document_response_format(expected_type)
        schema = response_format["json_schema"]["schema"]

        prompt = (
            (SERVICE_ROOT / "prompts" / "system.txt")
            .read_text(encoding="utf-8")
            + "\nExpected document type: "
            + str(expected_type or "unspecified")
            + "\nIdentify the actual document type independently."
            + "\nReturn JSON matching this exact schema:\n"
            + json.dumps(schema)
            + "\nNever invent information."
            + "\nUse null for unreadable or absent fields."
            + "\nReturn JSON only."
        )

        if expected_type == "driving_license":
            prompt += (
                "\nDRIVING LICENSE FIELD RULES:"
                "\nField 4c, when present on the numbered layout, is the issuing authority."
                "\nATTT or A.T.T.T. is an authority, never a CIN."
                "\nField 4d is the national identifier on the applicable numbered layout."
                "\nA Tunisian CIN must contain exactly eight digits."
                "\nField 5 is the driving licence number on that layout."
                "\nPreserve leading zeros and printed separators."
                "\nNever substitute the CIN for the licence number."
                "\nRead each value from its own visible label."
                "\nReturn null if the association is uncertain."
            )

        if expected_type == "driving_license":
            prompt += (
                "\nSTRICT_IDENTIFIER_EVIDENCE_V2:"
                "\nRead the physical labels and their adjacent values independently."
                "\nOn the numbered Tunisian licence, 4d is CIN and 5 is licence number."
                "\nFor older layouts use the explicit printed labels."
                "\nCopy the visible CIN into raw_visible_fields.cin_label_value."
                "\nCopy the visible licence number into raw_visible_fields.permit_label_value."
                "\nUse null when either label or value cannot be read."
                "\nfields.nationalId must match cin_label_value."
                "\nfields.licenseNumber must match permit_label_value."
                "\nNever use the value beside 4d as the value beside 5."
                "\nPreserve all printed separators and leading zeros."
                "\nIf the two identifiers are ambiguous, return null."
                "\nDo not list categories unless they are visibly authorized."
            )

        if expected_type == "vehicle_registration":
            prompt += (
                "\nTUNISIAN_REGISTRATION_LAYOUT_V1:"
                "\nExtract the four critical fields independently."
                "\nPLATE: inspect the entire left vertical strip."
                "\nThe registration may be printed vertically."
                "\nRead both numeric groups and the country marker."
                "\nInspect the entire vertical registration strip."
                "\nOn the upright card layout with a vertical left strip:"
                "\nRead the series number at the bottom."
                "\nRead the registration number at the top."
                "\nReturn both groups in SERIES TU NUMBER order."
                "\nAlways use the Latin marker TU instead of Arabic Tunisia."
                "\nNever return a partial ordinary Tunisian registration."
                "\nIf either numeric group is unreadable, return null."
                "\nFor ordinary Tunisian plates, use SERIES TU NUMBER."
                "\nPreserve all visible digits and leading zeros."
                "\nDo not invent a missing registration group."
                "\nBRAND: read the Constructeur field."
                "\nVIN: read the N. Serie du type field."
                "\nPreserve the exact VIN characters."
                "\nVEHICLE TYPE: read ONLY Type constructeur."
                "\nThis field may contain a short numeric code."
                "\nDo not confuse it with Genre du vehicule."
                "\nDo not confuse it with Type commercial."
                "\nPrivate passenger car is a genre, not a constructor type."
                "\nNever derive vehicleType from the VIN."
                "\nReturn null for missing or unreadable fields."
                "\nMap registration to plateNumber."
                "\nMap constructeur to brand."
                "\nMap chassis number to vin."
                "\nMap Type constructeur to vehicleType."
            )

        if expected_type == "insurance":
            prompt += (
                "\nINSURANCE_EXTRACTION_V1:"
                "\nPrioritize the five essential insurance fields."
                "\nRead the insurance company, not the intermediary."
                "\nRead the contract or policy number."
                "\nRead the full insured person name."
                "\nInspect the entire insurance validity period."
                "\nExtract both validity dates independently."
                "\nSTART DATE: Date d'effet, Debut de validite, Du."
                "\nEND DATE: Date d'expiration, Echeance, Au."
                "\nFor a printed validity range, read both endpoints."
                "\nInspect French and Arabic labels."
                "\nDo not confuse validity dates with issue dates."
                "\nINSURANCE_RAW_DATES_V2:"
                "\nFor insurance dates, override earlier normalization instructions."
                "\nYou are a literal visual transcriber, not a date converter."
                "\nFind the validity section immediately below the contract table."
                "\nRead the value beside Du or the Arabic equivalent."
                "\nRead the value beside Au or the Arabic equivalent."
                "\nCopy each date exactly as visibly printed."
                "\nPreserve the original order of every digit."
                "\nPreserve the original date separators."
                "\nDo NOT convert DD/MM/YYYY into YYYY-MM-DD."
                "\nThe server will normalize dates after extraction."
                "\nCheck every digit against the image before returning it."
                "\nDo not use the issue date printed near the signature."
                "\nDo not infer or calculate either validity date."
                "\nExclude printed hours from the date fields."
                "\nNever calculate an unknown date from another date."
                "\nNever assume a one-year insurance period."
                "\nIf only one date is readable, preserve that date."
                "\nReturn null only for genuinely unreadable dates."
                "\nRead the VIN independently for vehicle comparison."
                "\nOther vehicle information is complementary."
            )

        encoded = base64.b64encode(image).decode("ascii")

        payload = {
            "messages": [{
                "role": "user",
                "content": [
                    {
                        "type": "text",
                        "text": prompt,
                    },
                    {
                        "type": "image_url",
                        "image_url": {
                            "url": f"data:{mime_type};base64,{encoded}"
                        },
                    },
                ],
            }],
            "temperature": 0,
            "chat_template_kwargs": {
                "enable_thinking": False
            },
            "max_tokens": 3500,
        }

        try:
            response = self.session.post(
                endpoint,
                json=payload,
                headers={
                    "Authorization": "Bearer " + token,
                    "Content-Type": "application/json",
                },
                timeout=(10, 120),
                allow_redirects=False,
            )
        except requests.Timeout as exc:
            raise ProviderError(
                "PROVIDER_TIMEOUT",
                "Cloudflare timed out.",
                504,
                True,
            ) from exc
        except requests.RequestException as exc:
            raise ProviderError(
                "PROVIDER_UNAVAILABLE",
                "Cloudflare is unavailable.",
                503,
                True,
            ) from exc

        if response.status_code == 429:
            raise ProviderError(
                "PROVIDER_RATE_LIMITED",
                "Cloudflare quota reached.",
                429,
                True,
            )

        if response.status_code != 200:
            raise ProviderError(
                "PROVIDER_REJECTED",
                "Cloudflare rejected the request.",
                502,
                False,
            )

        try:
            body = response.json()

            if body.get("success") is not True:
                raise ValueError("Provider failure")

            content = body["result"]["choices"][0]["message"]["content"]

            if not isinstance(content, str):
                raise ValueError("Invalid response content")

            content = content.strip()

            fenced = re.fullmatch(
                r"```(?:json)?\s*(.*?)\s*```",
                content,
                flags=re.DOTALL | re.IGNORECASE,
            )

            if fenced:
                content = fenced.group(1)

            result = json.loads(content)

            validate(result, schema)

            if expected_type == "insurance":
                import logging

                def date_status(value):
                    if not value:
                        return "MISSING"

                    for fmt in (
                        "%Y-%m-%d",
                        "%d/%m/%Y",
                        "%d-%m-%Y",
                        "%d.%m.%Y",
                    ):
                        try:
                            datetime.strptime(value.strip(), fmt)
                            return "VALID_FORMAT"
                        except (ValueError, AttributeError):
                            pass

                    return "INVALID_FORMAT"

                from datetime import datetime

                start_status = date_status(
                    result["fields"].get("startDate")
                )
                end_status = date_status(
                    result["fields"].get("endDate")
                )

                logging.getLogger(__name__).warning(
                    "Insurance date extraction: start=%s end=%s",
                    start_status,
                    end_status,
                )


            if expected_type == "vehicle_registration":
                fields = result["fields"]
                normalize_registration_plate(
                    fields, result["warnings"]
                )
                vehicle_type = (fields.get("vehicleType") or "").strip()

                genre_values = {
                    "\u0633\u064a\u0627\u0631\u0629 \u062e\u0627\u0635\u0629",
                    "\u0633\u064a\u0627\u0631\u0629 \u0633\u064a\u0627\u062d\u064a\u0629",
                    "voiture particuliere",
                    "voiture particuli\u00e8re",
                    "vehicule particulier",
                    "tourisme",
                    "passenger car",
                    "private car",
                }

                normalized_type = " ".join(
                    vehicle_type.casefold().split()
                )

                if normalized_type in genre_values:
                    fields["vehicleType"] = None
                    result["warnings"].append(
                        "unverified_identifier:vehicleType"
                    )

            if expected_type == "driving_license":
                fields = result["fields"]
                visible = result["raw_visible_fields"]
                warnings = result["warnings"]

                cin = (fields.get("nationalId") or "").strip()
                permit = (fields.get("licenseNumber") or "").strip()

                def evidence_values(*keys):
                    return {
                        str(visible[key]).strip()
                        for key in keys
                        if visible.get(key)
                    }

                cin_values = evidence_values(
                    "cin_label_value",
                    "nationalId",
                    "national_id",
                    "cin",
                    "CIN",
                    "numero_cin",
                    "numero_de_cin",
                )

                permit_values = evidence_values(
                    "permit_label_value",
                    "numero_du_permis",
                    "numero_de_permis",
                    "numero_permis",
                    "licenseNumber",
                    "license_number",
                    "licence_number",
                    "permit_number",
                )

                cin_evidence = (
                    next(iter(cin_values))
                    if len(cin_values) == 1 else ""
                )

                permit_evidence = (
                    next(iter(permit_values))
                    if len(permit_values) == 1 else ""
                )

                if cin and (
                    not re.fullmatch(r"[0-9]{8}", cin)
                    or cin != cin_evidence
                ):
                    fields["nationalId"] = None
                    warnings.append("unverified_identifier:nationalId")

                if permit and (
                    not permit_evidence
                    or permit != permit_evidence
                    or (
                        any(
                            re.sub(r"[^0-9]", "", permit)
                            == re.sub(r"[^0-9]", "", value)
                            for value in cin_values
                        )
                    )
                ):
                    fields["licenseNumber"] = None
                    warnings.append("unverified_identifier:licenseNumber")


            result["fields"] = {
                **dict.fromkeys(FIELD_NAMES),
                **result["fields"],
            }

            return result

        except (
            ValueError,
            KeyError,
            IndexError,
            TypeError,
            ValidationError,
        ) as exc:
            raise ProviderError(
                "INVALID_MODEL_RESPONSE",
                "Cloudflare returned invalid structured data.",
                502,
                True,
            ) from exc

def normalize_registration_plate(fields, warnings):
    marker = r"(?:TUNISIE|TUNISIA|TU|\u062a\u0648\u0646\u0633)"
    complete = set()
    ordinary_detected = False

    for key in ("plateNumber", "vehicleRegistration"):
        value = fields.get(key)

        if not value:
            continue

        value = str(value).strip().upper()
        value = re.sub(r"[\u200e\u200f\u202a-\u202e]", "", value)

        if re.search(marker, value):
            ordinary_detected = True

            match = re.fullmatch(
                r"([0-9]+)\s*" + marker + r"\s*([0-9]+)",
                value
            )

            if match:
                series, number = match.groups()

                if len(series) == 4 and 1 <= len(number) <= 3:
                    series, number = number, series
                    warnings.append("plate_order_corrected")

                if 1 <= len(series) <= 3 and 1 <= len(number) <= 4:
                    complete.add(series + " TU " + number)


    if not ordinary_detected:
        return

    if len(complete) == 1:
        plate = next(iter(complete))
        fields["plateNumber"] = plate
        fields["vehicleRegistration"] = plate
    else:
        fields["plateNumber"] = None
        fields["vehicleRegistration"] = None
        warnings.append("unverified_identifier:plateNumber")
