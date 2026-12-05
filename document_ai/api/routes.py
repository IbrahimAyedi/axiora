import os
import time
from hashlib import sha256
from threading import Lock
from flask import Blueprint, current_app, g, jsonify, request

from api.auth import error, require_auth
from config import DEFAULT_MODEL, env_bool, env_int
from extraction.image_processing import ImageValidationError, prepare_image
from extraction.local_vision import FIELDS as LOCAL_FIELDS, LOCAL_ENGINE, LOCAL_MODEL, LocalVisionClient
from extraction.openrouter import OpenRouterClient, ProviderError
from extraction.cloudflare import CloudflareClient, MODEL as CLOUDFLARE_MODEL
from schemas import DOCUMENT_FIELDS
from extraction.validation import canonical_type, validate_and_normalize
from schemas import REQUIRED_FIELDS


documents = Blueprint("documents", __name__, url_prefix="/api/documents")
_photo_lock = Lock()
LOCAL_REQUIRED_FIELDS = {
    **REQUIRED_FIELDS,
    "vehicle_registration": ("plateNumber", "brand", "vehicleType", "vin"),
    "insurance": ("companyName", "contractNumber", "insuredFullName", "startDate", "endDate"),
}

# SHA-256 of the exact synthetic JPEGs in smart_constat/test/fixtures.
DEMO_IMAGES = {
    "driving_license": "b41ae73969c7e2ee46e0e0a8ad6958a3abeabd72643bcf4f80db4d51f5acc11b",
    "insurance": "80706b49297ca70cbddeb7f26d61a52b3c2858c38ebf497ed671caa176b797f5",
    "vehicle_registration": "7720e1356b7bce9b3e609de459444725512890589ad0a21332819084dae2705a",
}


def cloudflare_real_documents_enabled():
    return (
        os.getenv("AXIORA_AI_AUTH_MODE") == "fastify"
        and env_bool("DOCUMENT_AI_CLOUDFLARE_ALLOW_REAL_DOCUMENTS")
        and not env_bool("DOCUMENT_AI_SYNTHETIC_ONLY")
    )


@documents.get("/health")
def health():
    if env_bool("DOCUMENT_AI_LOCAL_VISION_PILOT"):
        return jsonify({"ok": True, "service": "ocr", "engine": LOCAL_ENGINE, "model": LOCAL_MODEL})
    if os.getenv("DOCUMENT_AI_PROVIDER") == "cloudflare":
        account = os.getenv("CLOUDFLARE_ACCOUNT_ID", "").strip()
        configured = (
            len(account) == 32
            and bool(os.getenv("CLOUDFLARE_API_TOKEN", "").strip())
        )

        return jsonify({
            "ok": True,
            "service": "ocr",
            "engine": "cloudflare-vision",
            "model": CLOUDFLARE_MODEL,
            "configured": configured,
            "real_documents_enabled": cloudflare_real_documents_enabled(),
        })

    configured = bool(os.getenv("OPENROUTER_API_KEY", "").strip())
    model = os.getenv("OPENROUTER_MODEL", DEFAULT_MODEL).strip()
    return jsonify({"ok": True, "service": "ocr", "engine": "openrouter-vision", "model": model, "configured": configured and model.endswith(":free"), "approved_synthetic_photo": bool(
        os.getenv("DOCUMENT_AI_SYNTHETIC_PHOTO_SHA256")
        and os.getenv("DOCUMENT_AI_SYNTHETIC_PHOTO_UID")
        and os.getenv("DOCUMENT_AI_SYNTHETIC_PHOTO_SESSION_SHA256")
        and os.getenv("DOCUMENT_AI_SYNTHETIC_PHOTO_TYPE") in DEMO_IMAGES
    )})


@documents.post("/extract")
@require_auth
def extract():
    started = time.monotonic()
    upload = request.files.get("image")
    if upload is None:
        return error("IMAGE_REQUIRED", "An image upload is required.", 400)
    expected = canonical_type(request.form.get("document_type"))
    if expected not in {"", "driving_license", "insurance", "vehicle_registration", "unknown"}:
        return error("INVALID_DOCUMENT_TYPE", "Unsupported expected document type.", 400)
    try:
        max_bytes = env_int("OCR_MAX_UPLOAD_BYTES_MB", 12) * 1024 * 1024
        uploaded = upload.read(max_bytes + 1)
        if request.form.getlist("local_vision_only"):
            if not env_bool("DOCUMENT_AI_LOCAL_VISION_PILOT"):
                return error("LOCAL_VISION_NOT_ENABLED", "Local Vision is disabled.", 422)
            if (os.getenv("AXIORA_AI_AUTH_MODE") != "fastify" or
                    request.form.getlist("local_vision_only") != ["1"] or
                    request.form.getlist("external_demo_consent") or expected not in LOCAL_FIELDS):
                return error("LOCAL_VISION_REQUEST_INVALID", "Invalid local Vision request.", 422)
            raw, _, _ = prepare_image(uploaded, max_bytes, env_int("OCR_MAX_IMAGE_PIXELS", 25_000_000))
            client = current_app.config.get("LOCAL_VISION_CLIENT") or LocalVisionClient()
            normalized = validate_and_normalize(
                client.extract(raw, expected), expected, LOCAL_REQUIRED_FIELDS
            )
            if normalized.pop("type_mismatch"):
                return error("DOCUMENT_TYPE_MISMATCH", "The image does not match the selected document type.", 422)
            if not any(normalized["fields"].get(key) for key in LOCAL_FIELDS[expected]):
                return error("NO_READABLE_FIELDS", "No readable document field.", 422, True)
            normalized.pop("confidence", None)
            current_app.logger.info("document_extraction status=200 source=local_vision type=%s", expected)
            return jsonify({"success": True, "ok": True, "engine": LOCAL_ENGINE, "model": LOCAL_MODEL,
                            "processing_ms": round((time.monotonic() - started) * 1000), **normalized})
        if env_bool("DOCUMENT_AI_LOCAL_VISION_PILOT"):
            return error("LOCAL_VISION_REQUIRED", "Only local Vision is enabled.", 422)
        provider = os.getenv("DOCUMENT_AI_PROVIDER", "openrouter")

        if provider not in {"cloudflare", "openrouter"}:
            return error(
                "INVALID_PROVIDER",
                "Unsupported document provider.",
                503,
            )

        if provider == "cloudflare":

            if os.getenv("AXIORA_AI_AUTH_MODE") != "fastify":
                return error(
                    "AUTH_REQUIRED",
                    "Fastify authentication is required.",
                    403,
                )

            if expected not in DOCUMENT_FIELDS:
                return error(
                    "INVALID_DOCUMENT_TYPE",
                    "Unsupported document type.",
                    400,
                )

            if not cloudflare_real_documents_enabled():
                if DEMO_IMAGES.get(expected) != sha256(uploaded).hexdigest():
                    return error(
                        "SYNTHETIC_DOCUMENT_REQUIRED",
                        "Only approved test documents are enabled.",
                        422,
                    )

            raw, mime, _ = prepare_image(
                uploaded,
                max_bytes,
                env_int("OCR_MAX_IMAGE_PIXELS", 25_000_000),
            )

            client = (
                current_app.config.get("CLOUDFLARE_CLIENT")
                or CloudflareClient()
            )

            result = client.extract(raw, mime, expected)

            normalized = validate_and_normalize(
                result,
                expected,
                LOCAL_REQUIRED_FIELDS,
            )

            if expected == "insurance":
                known_codes = {
                    "image_truncated",
                    "malformed_vin",
                    "unrecognized_insurance_company",
                    "insurer_confused_with_intermediary",
                    "unknown_document_type",
                }

                known_fields = {
                    "contractNumber", "companyName",
                    "insuredFullName", "startDate", "endDate",
                    "vehicleSerialNumber", "vehicleRegistration",
                    "vehicleMake", "vehicleModelOrType",
                    "insuredAddress", "issueDate",
                    "vin", "plateNumber", "brand", "vehicleType",
                    "attestationNumber", "insuranceNumber",
                }

                safe_codes = []
                unknown_count = 0

                for warning in normalized.get("warnings", []):
                    prefix, _, field = warning.partition(":")

                    if warning in known_codes:
                        safe_codes.append(warning)
                    elif prefix in {
                        "missing_required",
                        "invalid_date",
                        "unverified_identifier",
                    } and field in known_fields:
                        safe_codes.append(warning)
                    else:
                        unknown_count += 1

                current_app.logger.warning(
                    "INSURANCE_REVIEW codes=%s unknown_count=%d",
                    safe_codes,
                    unknown_count,
                )


            if normalized.pop("type_mismatch"):
                return error(
                    "DOCUMENT_TYPE_MISMATCH",
                    "Unexpected document type.",
                    422,
                )

            if not any(
                normalized["fields"].get(key)
                for key in DOCUMENT_FIELDS[expected]
            ):
                return error(
                    "NO_READABLE_FIELDS",
                    "No readable document field.",
                    422,
                    True,
                )

            if expected == "driving_license":
                normalized["raw_visible_fields"] = {}

            current_app.logger.info(
                "document_extraction status=200 source=cloudflare type=%s",
                expected,
            )

            return jsonify({
                "success": True,
                "ok": True,
                "engine": "cloudflare-vision",
                "model": CLOUDFLARE_MODEL,
                "processing_ms": round(
                    (time.monotonic() - started) * 1000
                ),
                **normalized,
            })

        digest = sha256(uploaded).hexdigest()
        model = os.getenv("OPENROUTER_MODEL", DEFAULT_MODEL).strip()
        if not model.endswith(":free"):
            return error("FREE_MODEL_REQUIRED", "Document AI requires a free model.", 503)
        force_synthetic = env_bool("DOCUMENT_AI_SYNTHETIC_ONLY")
        fastify = os.getenv("AXIORA_AI_AUTH_MODE") == "fastify"
        synthetic_only = (
            fastify
            or force_synthetic
            or (model.endswith(":free") and not current_app.testing)
        )
        consent = request.form.getlist("external_demo_consent")
        if consent and consent != ["synthetic-free-v1"]:
            return error("SYNTHETIC_DOCUMENT_REQUIRED", "Only approved synthetic images are allowed.", 422)
        session = os.getenv("DOCUMENT_AI_SYNTHETIC_PHOTO_SESSION_SHA256")
        fixture = DEMO_IMAGES.get(expected) == digest
        approved_photo = (
            not fixture and fastify and model == DEFAULT_MODEL and bool(session)
            and consent == ["synthetic-free-v1"]
            and os.getenv("DOCUMENT_AI_SYNTHETIC_PHOTO_UID") == g.document_ai_identity["uid"]
            and session == g.document_ai_identity["session_sha256"]
            and expected in DEMO_IMAGES
            and expected == os.getenv("DOCUMENT_AI_SYNTHETIC_PHOTO_TYPE")
            and digest == os.getenv("DOCUMENT_AI_SYNTHETIC_PHOTO_SHA256")
        )
        if synthetic_only and not fixture and not approved_photo:
            return error("SYNTHETIC_DOCUMENT_REQUIRED", "Use the approved synthetic demo image for this document type.", 422)
        raw, mime, _ = prepare_image(uploaded, max_bytes, env_int("OCR_MAX_IMAGE_PIXELS", 25_000_000))
        if approved_photo:
            with _photo_lock:
                if current_app.config.get("SYNTHETIC_PHOTO_USED"):
                    return error("SYNTHETIC_PHOTO_ALREADY_USED", "This photo approval has already been used.", 422)
                current_app.config["SYNTHETIC_PHOTO_USED"] = True
        client = current_app.config.get("OPENROUTER_CLIENT") or OpenRouterClient()
        result = client.extract(raw, mime, expected or None)
        normalized = validate_and_normalize(result, expected or None)
    except ImageValidationError as exc:
        return error("UNPROCESSABLE_IMAGE", str(exc), 422)
    except ProviderError as exc:
        current_app.logger.warning(
            "DOCUMENT_PROVIDER_ERROR code=%s status=%s retryable=%s cause=%s",
            exc.code,
            exc.status,
            exc.retryable,
            type(exc.__cause__).__name__ if exc.__cause__ else "NONE",
        )
        return error(exc.code, str(exc), exc.status, exc.retryable)
    except ValueError:
        return error("INVALID_MODEL_RESPONSE", "Provider returned invalid structured data.", 502, True)
    if normalized.pop("type_mismatch"):
        return error("DOCUMENT_TYPE_MISMATCH", "The image does not match the selected document type.", 422)
    current_app.logger.info("document_extraction status=200 source=openrouter type=%s", normalized["document_type"])
    return jsonify({"success": True, "ok": True, "engine": "nemotron-3.5-super-vl", "model": model, "processing_ms": round((time.monotonic() - started) * 1000), **normalized})
