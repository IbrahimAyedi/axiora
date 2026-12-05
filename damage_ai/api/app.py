from __future__ import annotations

import base64
import math
import mimetypes
import os
import sys
import time
from collections import Counter, defaultdict
from pathlib import Path
from threading import Lock
from typing import Dict, List, Optional
from uuid import uuid4

from backend_env import load_backend_env

load_backend_env(Path(__file__).resolve().parent.parent / '.env')

from flask import Flask, g, jsonify, request, send_from_directory, url_for
from flask_cors import CORS
from PIL import Image, UnidentifiedImageError
from pipeline.engine import PanelPilotPipeline
from werkzeug.exceptions import HTTPException
from werkzeug.utils import secure_filename

import security as axiora_security
from security import (
    AdmissionGate,
    AdmissionRejected,
    AuthError,
    env_bool,
    require_auth,
    rate_limit_by_uid,
)


class ApiError(HTTPException):
    """HTTP error carrying a stable machine-readable code for API clients."""

    def __init__(self, message: str, error_code: str, status_code: int = 400):
        super().__init__(description=message)
        self.code = status_code
        self.error_code = error_code


STATUS_TO_ERROR_CODE = {
    400: "BAD_REQUEST",
    401: "UNAUTHORIZED",
    403: "FORBIDDEN",
    404: "NOT_FOUND",
    405: "METHOD_NOT_ALLOWED",
    413: "PAYLOAD_TOO_LARGE",
    415: "UNSUPPORTED_MEDIA_TYPE",
    422: "UNPROCESSABLE_ENTITY",
    429: "RATE_LIMITED",
    500: "INTERNAL_SERVER_ERROR",
    503: "SERVICE_UNAVAILABLE",
}


BASE_DIR = Path(__file__).resolve().parent
ROOT_DIR = BASE_DIR.parent

# Ensure project root is on sys.path so cost_estimator is importable from api/
_root_str = str(ROOT_DIR)
if _root_str not in sys.path:
    sys.path.insert(0, _root_str)

from estimator.vehicle import normalize_vehicle_make
from estimator.vin_decoder import decode_vin
from estimator.panel_cost import estimate_panel_cost

DAMAGE_MODEL_PATH = ROOT_DIR / os.getenv("DAMAGE_MODEL_PATH", "models/damage_best.pt")
PANEL_MODEL_PATH = ROOT_DIR / os.getenv("PANEL_MODEL_PATH", "models/panel_best.pt")

STORAGE_DIR = Path(os.getenv("API_STORAGE_DIR", str(ROOT_DIR / "outputs")))
if not STORAGE_DIR.is_absolute():
    STORAGE_DIR = ROOT_DIR / STORAGE_DIR

UPLOAD_DIR = STORAGE_DIR / "uploads"
RESULTS_DIR = STORAGE_DIR / "results"

ALLOWED_EXTENSIONS = {".jpg", ".jpeg", ".png", ".bmp", ".webp"}
PIL_FORMAT_TO_EXTENSION = {
    "JPEG": ".jpg",
    "PNG": ".png",
    "BMP": ".bmp",
    "WEBP": ".webp",
}
DEFAULT_CONF = float(os.getenv("YOLO_CONF", "0.25"))
DEFAULT_IOU = float(os.getenv("YOLO_IOU", "0.7"))
DEFAULT_IMGSZ = int(os.getenv("YOLO_IMGSZ", "640"))

# Part 6 hard limits (environment-configurable).
MAX_UPLOAD_MB = int(os.getenv("YOLO_MAX_UPLOAD_MB", os.getenv("MAX_UPLOAD_MB", "25")))
MAX_IMAGES_PER_REQUEST = int(os.getenv("YOLO_MAX_IMAGES_PER_REQUEST", "4"))
MAX_IMAGE_PIXELS = int(os.getenv("YOLO_MAX_IMAGE_PIXELS", "25000000"))
CONF_RANGE = (0.01, 0.99)
IOU_RANGE = (0.10, 0.90)
IMGSZ_RANGE = (320, 1288)  # multiples of stride 32 supported by Ultralytics
BASE64_MAX_BYTES = int(os.getenv("YOLO_BASE64_MAX_BYTES", str(3 * 1024 * 1024)))
RESULT_TTL_HOURS = float(os.getenv("YOLO_RESULT_TTL_HOURS", "24"))

# Hard decompression-bomb guard for every decode in this process.
Image.MAX_IMAGE_PIXELS = MAX_IMAGE_PIXELS

model_lock = Lock()
loaded_model: Optional[PanelPilotPipeline] = None
_admission: Optional[AdmissionGate] = None


def get_admission() -> AdmissionGate:
    global _admission
    if _admission is None:
        max_concurrent = int(os.getenv("YOLO_MAX_CONCURRENT", "1"))
        max_waiting = int(os.getenv("YOLO_MAX_QUEUE", "8"))
        _admission = AdmissionGate(max_concurrent, max_waiting)
    return _admission


def create_app() -> Flask:
    app = Flask(__name__)
    app.config["MAX_CONTENT_LENGTH"] = MAX_UPLOAD_MB * 1024 * 1024
    app.config["AXIORA_REQUIRE_VERIFIED_EMAIL"] = env_bool(
        "AXIORA_REQUIRE_VERIFIED_EMAIL", True
    )

    # Deliberate CORS: no wildcard in any configuration. Native Flutter apps
    # do not need CORS; only explicitly allow-listed web origins are granted.
    allowed_origins = [
        origin.strip()
        for origin in os.getenv("AXIORA_WEB_ORIGINS", "").split(",")
        if origin.strip()
    ]
    if allowed_origins:
        CORS(
            app,
            resources={r"/api/*": {"origins": allowed_origins}},
            methods=["GET", "POST", "OPTIONS"],
            allow_headers=["Authorization", "Content-Type", "Accept"],
            supports_credentials=False,
        )
    else:
        CORS(app, resources={r"/api/*": {"origins": []}})

    UPLOAD_DIR.mkdir(parents=True, exist_ok=True)
    RESULTS_DIR.mkdir(parents=True, exist_ok=True)

    axiora_security.register_request_id(app)

    register_routes(app)
    register_error_handlers(app)
    return app


def register_routes(app: Flask) -> None:
    @app.get("/")
    def index():
        return jsonify(
            {
                "ok": True,
                "service": "damage",
            }
        )

    @app.get("/test")
    def test_client():
        if not parse_env_bool("API_ENABLE_TEST_PAGE", default=False):
            raise ApiError("Not available.", "NOT_FOUND", 404)
        return send_from_directory(BASE_DIR, "test_client.html", as_attachment=False)

    @app.get("/health")
    def health():
        # Public liveness only. Never exposes model path or internals.
        return jsonify({"ok": True, "service": "damage"})

    @app.get("/api/health/details")
    @require_auth
    def health_details():
        # Authenticated diagnostics: safe operational facts only, no paths.
        return jsonify(
            {
                "ok": True,
                "service": "damage",
                "pipeline": "PanelPilot",
                "model_exists": DAMAGE_MODEL_PATH.exists() and PANEL_MODEL_PATH.exists(),
                "max_upload_mb": MAX_UPLOAD_MB,
                "max_images_per_request": MAX_IMAGES_PER_REQUEST,
            }
        )

    @app.get("/api/classes")
    @require_auth
    def classes():
        model = get_model()
        return jsonify({"classes": normalize_names(model.names), "panel_classes": normalize_names(model.panel_names)})

    @app.post("/api/predict")
    @require_auth
    @rate_limit_by_uid(
        int(os.getenv("YOLO_RATE_LIMIT_PER_MIN", "15")), 60.0, scope="yolo_predict",
        config_key="YOLO_RATE_LIMIT_PER_MIN",
    )
    def predict():
        reject_url_parameters()

        conf = parse_float("conf", DEFAULT_CONF)
        iou = parse_float("iou", DEFAULT_IOU)
        imgsz = parse_int("imgsz", DEFAULT_IMGSZ)
        validate_inference_params(conf, iou, imgsz)
        include_base64 = parse_bool("include_base64", default=False)

        vehicle, region = parse_vehicle_info()

        request_id = uuid4().hex
        upload_dir = UPLOAD_DIR / request_id
        result_dir = RESULTS_DIR / request_id

        files = collect_uploaded_files(required=True)
        if len(files) > MAX_IMAGES_PER_REQUEST:
            raise ApiError(
                f"Too many images: {len(files)} > {MAX_IMAGES_PER_REQUEST}.",
                "TOO_MANY_IMAGES",
                400,
            )

        try:
            get_admission().acquire()
        except AdmissionRejected as rejected:
            raise ApiError(rejected.message, rejected.code, rejected.status)

        saved_paths: List[Path] = []
        upload_dir_ready = False
        result_dir_ready = False
        try:
            upload_dir.mkdir(parents=True, exist_ok=True)
            upload_dir_ready = True
            result_dir.mkdir(parents=True, exist_ok=True)
            result_dir_ready = True
            saved_paths = save_uploaded_images(files, upload_dir)

            model = get_model()

            response_results = []
            names = normalize_names(model.names)

            with model_lock:
                for image_path in saved_paths:
                    annotated_name = f"{image_path.stem}_detected.jpg"
                    annotated_path = result_dir / annotated_name
                    try:
                        payload = model.analyze(image_path, annotated_path, conf=conf, iou=iou, imgsz=imgsz)
                    except Exception as exc:
                        app.logger.error("inference_failed request_id=%s err=%s", request_id, exc.__class__.__name__)
                        raise ApiError("PanelPilot inference failed.", "PREDICTION_FAILED", 500) from exc
                    payload["annotated_image"] = annotated_name
                    # Relative route resolves to the caller's Android/LAN host, never server localhost.
                    payload["annotated_image_url"] = url_for("result_image", request_id=request_id, filename=annotated_name)
                    if include_base64 and annotated_path.stat().st_size <= BASE64_MAX_BYTES:
                        payload["annotated_image_base64"] = image_to_data_url(annotated_path)
                    payload["cost_estimation"] = estimate_panel_cost(vehicle, payload["damage_items"], region)
                    payload["cost_estimate"] = payload["cost_estimation"]
                    payload["estimated_cost"] = payload["cost_estimation"]["recommended_total"]
                    response_results.append(payload)

            # Commit trusted metadata only after every result artifact of this
            # request exists; only a metadata-committed directory survives.
            write_result_metadata(request_id, owner_uid=g.uid)
        except BaseException:
            # Failed request: remove ONLY this request's own result artifacts
            # so no metadata-free result directory is ever retained.
            if result_dir_ready:
                remove_result_dir_confined(result_dir)
            raise
        finally:
            # Uploaded originals are never retained, on success or failure.
            for image_path in list(saved_paths):
                unlink_confined(image_path, upload_dir)
            if upload_dir_ready:
                try:
                    upload_dir.rmdir()
                except OSError:
                    pass
            get_admission().release()

        purge_expired_results()

        total_detections = sum(item["detections_count"] for item in response_results)
        detected_images = sum(1 for item in response_results if item["damage_detected"])

        return jsonify(
            {
                "success": True,
                "ok": True,
                "request_id": request_id,
                "images_count": len(response_results),
                "damage_detected": total_detections > 0,
                "detected_images_count": detected_images,
                "total_detections": total_detections,
                "pipeline": "PanelPilot",
                "severity": response_results[0]["severity"],
                "cost_estimate": response_results[0]["cost_estimate"],
                "estimated_cost": response_results[0]["estimated_cost"],
                "conf": conf,
                "iou": iou,
                "imgsz": imgsz,
                "results": response_results,
            }
        )

    @app.get("/api/results/<request_id>/<path:filename>")
    @require_auth
    def result_image(request_id: str, filename: str):
        safe_request_id = secure_filename(request_id)
        if not safe_request_id:
            raise ApiError("Invalid request id.", "BAD_REQUEST", 400)

        meta = read_result_metadata(safe_request_id)
        if meta is None:
            raise ApiError("Result not found.", "NOT_FOUND", 404)
        if meta.get("owner_uid") != g.uid:
            # Authenticated but not the owner: indistinguishable from missing.
            raise ApiError("Result not found.", "NOT_FOUND", 404)
        expiry = float(meta.get("expiry", 0))
        if time.time() > expiry:
            purge_result_dir(safe_request_id)
            raise ApiError("Result not found.", "NOT_FOUND", 404)

        return send_from_directory(RESULTS_DIR / safe_request_id, filename, as_attachment=False)


def reject_url_parameters() -> None:
    """Remote URL input mode was removed in Part 6 (SSRF surface, zero callers).

    Requests carrying image_url / image_urls are rejected before any work and
    no remote fetching code exists anywhere in the request path.
    """
    if request.is_json:
        data = request.get_json(silent=True) or {}
        if "image_url" in data or "image_urls" in data:
            raise ApiError(
                "Remote URL input is not supported. Upload image files via "
                "multipart/form-data field 'images'.",
                "UNSUPPORTED_URL_INPUT",
                400,
            )


def validate_inference_params(conf: float, iou: float, imgsz: int) -> None:
    if not math.isfinite(conf) or not (CONF_RANGE[0] <= conf <= CONF_RANGE[1]):
        raise ApiError(
            f"conf must be between {CONF_RANGE[0]} and {CONF_RANGE[1]}.",
            "INVALID_PARAMETER",
            400,
        )
    if not math.isfinite(iou) or not (IOU_RANGE[0] <= iou <= IOU_RANGE[1]):
        raise ApiError(
            f"iou must be between {IOU_RANGE[0]} and {IOU_RANGE[1]}.",
            "INVALID_PARAMETER",
            400,
        )
    if not (IMGSZ_RANGE[0] <= imgsz <= IMGSZ_RANGE[1]):
        raise ApiError(
            f"imgsz must be between {IMGSZ_RANGE[0]} and {IMGSZ_RANGE[1]}.",
            "INVALID_PARAMETER",
            400,
        )


def result_meta_path(request_id: str) -> Path:
    return RESULTS_DIR / request_id / "meta.json"


def write_result_metadata(request_id: str, owner_uid: str) -> None:
    import json

    meta = {
        "request_id": request_id,
        "owner_uid": owner_uid,
        "created_at": time.time(),
        "expiry": time.time() + RESULT_TTL_HOURS * 3600.0,
    }
    meta_path = result_meta_path(request_id)
    tmp_path = meta_path.with_name(meta_path.name + ".tmp")
    tmp_path.write_text(json.dumps(meta), encoding="utf-8")
    # Atomic commit: readers never observe a partially written meta.json.
    os.replace(str(tmp_path), str(meta_path))


def read_result_metadata(request_id: str) -> Optional[dict]:
    import json

    path = result_meta_path(request_id)
    if not path.exists():
        return None
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None


def purge_result_dir(request_id: str) -> None:
    import shutil

    target = RESULTS_DIR / request_id
    if target.exists():
        shutil.rmtree(target, ignore_errors=True)


def purge_expired_results() -> int:
    now = time.time()
    purged = 0
    if not RESULTS_DIR.exists():
        return purged
    for entry in RESULTS_DIR.iterdir():
        if not entry.is_dir():
            continue
        meta = read_result_metadata(entry.name)
        if meta is None:
            # Legacy directory without ownership metadata: unreachable under
            # the new authorization model; leave historical data untouched.
            continue
        if now > float(meta.get("expiry", 0)):
            purge_result_dir(entry.name)
            purged += 1
    return purged


def unlink_confined(path: Path, root: Path) -> None:
    """Unlink a server-generated path, refusing anything outside root."""
    try:
        resolved = Path(path).resolve()
        if resolved.parent != Path(root).resolve():
            return
        resolved.unlink(missing_ok=True)
    except OSError:
        pass


def remove_result_dir_confined(result_dir: Path) -> None:
    """Remove ONLY a direct child of RESULTS_DIR (this request's result dir)."""
    import shutil

    try:
        root = RESULTS_DIR.resolve()
        target = Path(result_dir).resolve()
        if target.parent != root:
            return
        shutil.rmtree(target, ignore_errors=True)
    except OSError:
        pass


def register_error_handlers(app: Flask) -> None:
    @app.errorhandler(Exception)
    def handle_error(error):
        if isinstance(error, ApiError):
            status_code = error.code
            message = error.description
            error_code = error.error_code
        elif isinstance(error, HTTPException):
            status_code = error.code or 500
            message = error.description
            error_code = STATUS_TO_ERROR_CODE.get(status_code, "HTTP_ERROR")
            if status_code == 413:
                message = "Request payload too large."
                error_code = "PAYLOAD_TOO_LARGE"
        else:
            # Never leak raw exception text or internals to clients.
            app.logger.error(
                "unhandled_exception request_id=%s uid=%s err=%s",
                getattr(g, "request_id", "-"),
                getattr(g, "uid_hash", "-"),
                error.__class__.__name__,
            )
            status_code = 500
            message = "Internal server error."
            error_code = "INTERNAL_SERVER_ERROR"

        return (
            jsonify(
                {
                    "success": False,
                    "ok": False,
                    "error": message,
                    "code": error_code,
                    "request_id": getattr(g, "request_id", None),
                }
            ),
            status_code,
        )


def parse_env_bool(name: str, default: bool) -> bool:
    value = os.getenv(name)
    if value in (None, ""):
        return default
    return value.strip().lower() in {"1", "true", "yes", "on"}


def get_model() -> PanelPilotPipeline:
    global loaded_model
    if loaded_model is None:
        with model_lock:
            if loaded_model is None:
                if not DAMAGE_MODEL_PATH.is_file() or not PANEL_MODEL_PATH.is_file():
                    raise ApiError("PanelPilot models are unavailable.", "MODEL_NOT_LOADED", 503)
                try:
                    loaded_model = PanelPilotPipeline(DAMAGE_MODEL_PATH, PANEL_MODEL_PATH)
                except Exception as exc:
                    raise ApiError("PanelPilot models failed to load.", "MODEL_NOT_LOADED", 503) from exc
    return loaded_model


def collect_uploaded_files(required: bool = True):
    files = []
    for field_name in ("images", "image", "files", "file"):
        files.extend(request.files.getlist(field_name))

    files = [file for file in files if file and file.filename]
    if not files and required:
        raise ApiError(
            "Upload at least one image using form-data field 'images'.",
            "MISSING_IMAGE",
            400,
        )

    return files


def save_uploaded_images(files, upload_dir: Path) -> List[Path]:
    """Persist uploads under server-generated names.

    Cleanup guarantee: every file this helper creates is removed by the helper
    itself if any later file fails, so the caller never depends on receiving a
    return value to know which files require cleanup.
    """
    saved_paths: List[Path] = []
    try:
        for index, file in enumerate(files, start=1):
            original_name = secure_filename(file.filename or f"image_{index}.jpg")
            if not original_name:
                original_name = f"image_{index}.jpg"

            extension = Path(original_name).suffix.lower()
            if extension not in ALLOWED_EXTENSIONS:
                allowed = ", ".join(sorted(ALLOWED_EXTENSIONS))
                raise ApiError(
                    f"Unsupported file type '{extension}'. Allowed types: {allowed}",
                    "INVALID_FILE",
                    415,
                )

            # Server-generated storage name; client filename is never used on disk.
            image_path = upload_dir / f"{index:03d}_upload{extension}"
            # Register before writing to disk so a failed save can never leak
            # a partially written file.
            saved_paths.append(image_path)
            file.save(image_path)
            validate_image(image_path)

        return saved_paths
    except BaseException:
        for image_path in list(saved_paths):
            unlink_confined(image_path, upload_dir)
        raise


def validate_image(image_path: Path) -> None:
    """Full safe decode: real decodability, format allowlist, pixel bomb guard."""
    try:
        with Image.open(image_path) as image:
            fmt = image.format
            width, height = image.size
            image.load()
            color_range = (
                image.resize((64, 64)).convert("RGB").getextrema()
                if 0 < width * height <= MAX_IMAGE_PIXELS else None
            )
    except Image.DecompressionBombError as exc:
        image_path.unlink(missing_ok=True)
        raise ApiError(
            "Image dimensions exceed the allowed maximum.",
            "IMAGE_PIXELS_EXCEEDED",
            413,
        ) from exc
    except (UnidentifiedImageError, OSError, Exception) as exc:
        image_path.unlink(missing_ok=True)
        raise ApiError(
            "Uploaded file is not a valid image.",
            "INVALID_FILE",
            422,
        ) from exc

    if fmt not in PIL_FORMAT_TO_EXTENSION:
        image_path.unlink(missing_ok=True)
        raise ApiError(
            "Unsupported image format. Allowed formats: JPEG, PNG, BMP, WEBP.",
            "UNSUPPORTED_CONTENT_TYPE",
            415,
        )

    if width <= 0 or height <= 0 or width * height > MAX_IMAGE_PIXELS:
        image_path.unlink(missing_ok=True)
        raise ApiError(
            "Image dimensions exceed the allowed maximum.",
            "IMAGE_PIXELS_EXCEEDED",
            413,
        )
    if color_range and all(high - low <= 2 for low, high in color_range):
        raise ApiError("The image contains no discernible details.", "NO_IMAGE_DETAIL", 422)


def image_to_data_url(image_path: Path) -> str:
    mime_type = mimetypes.guess_type(image_path.name)[0] or "image/jpeg"
    encoded = base64.b64encode(image_path.read_bytes()).decode("ascii")
    return f"data:{mime_type};base64,{encoded}"


def parse_vehicle_info():
    """Return (vehicle_dict, region_str) from form fields or JSON body. All fields optional."""
    if request.is_json:
        data = request.get_json(silent=True) or {}
        make = data.get("make", "Any")
        model = data.get("model", "Any")
        year = data.get("year", "Any")
        region = data.get("region", "Tunis")
    else:
        make = request.form.get("make", "Any")
        model = request.form.get("model", "Any")
        year = request.form.get("year", "Any")
        region = request.form.get("region", "Tunis")

    def _clean(val, default):
        s = str(val).strip() if val is not None else ""
        return s if s else default

    vehicle = {
        "make": normalize_vehicle_make(_clean(make, "Any")),
        "model": _clean(model, "Any"),
        "year": _clean(year, "Any"),
    }
    prefix = data.get("vin_prefix") if request.is_json else request.form.get("vin_prefix")

    if isinstance(prefix, str) and len(prefix) == 11 and prefix[8] == "*":
        decoded = decode_vin(prefix)

        if decoded:
            decoded_make = normalize_vehicle_make(decoded["make"])

            if vehicle["make"].casefold() in ("any", decoded_make.casefold()):
                vehicle["decoded_model"] = decoded["model"]
                vehicle["decoded_model_year"] = decoded["year"]
                vehicle["identification_source"] = "NHTSA_vPIC_partial"

                if vehicle["make"] == "Any":
                    vehicle["make"] = decoded_make

                if vehicle["model"] == "Any":
                    vehicle["model"] = decoded["model"]

    return vehicle, _clean(region, "Tunis")


def normalize_names(names) -> Dict[int, str]:
    return {int(key): value for key, value in names.items()}


def get_param(name: str):
    """Look up a request parameter from form data, query args, or a JSON body, in that order."""
    value = request.form.get(name, request.args.get(name))
    if value not in (None, ""):
        return value
    if request.is_json:
        data = request.get_json(silent=True) or {}
        json_value = data.get(name)
        if json_value not in (None, ""):
            return json_value
    return None


def parse_float(name: str, default: float) -> float:
    value = get_param(name)
    if value in (None, ""):
        return default

    try:
        parsed = float(value)
    except (TypeError, ValueError) as exc:
        raise ApiError(f"'{name}' must be a number.", "INVALID_PARAMETER", 400) from exc
    if not math.isfinite(parsed):
        raise ApiError(
            f"'{name}' must be a finite number.", "INVALID_PARAMETER", 400)
    return parsed


def parse_int(name: str, default: int) -> int:
    value = get_param(name)
    if value in (None, ""):
        return default

    try:
        if isinstance(value, float):
            if not value.is_integer():
                raise ValueError
            value = int(value)
        parsed = int(value)
    except (TypeError, ValueError) as exc:
        raise ApiError(f"'{name}' must be an integer.", "INVALID_PARAMETER", 400) from exc
    if not math.isfinite(parsed):
        raise ApiError(
            f"'{name}' must be a finite integer.", "INVALID_PARAMETER", 400)
    return parsed


def parse_bool(name: str, default: bool) -> bool:
    value = get_param(name)
    if value in (None, ""):
        return default

    if isinstance(value, bool):
        return value

    return str(value).strip().lower() in {"1", "true", "yes", "on"}


app = create_app()


if __name__ == "__main__":
    host = os.getenv("API_HOST", "0.0.0.0")
    port = int(os.getenv("API_PORT", "5051"))
    debug = parse_env_bool("API_DEBUG", default=False)
    loopback = host in ("127.0.0.1", "localhost", "::1")
    if debug and not loopback:
        if not parse_env_bool("API_ALLOW_UNSAFE_DEBUG", default=False):
            raise SystemExit(
                "Refusing to start: API_DEBUG=true with a non-loopback bind "
                "exposes the Werkzeug debugger. Set API_ALLOW_UNSAFE_DEBUG=1 "
                "to override explicitly."
            )
        print("WARNING: unsafe debug startup forced via API_ALLOW_UNSAFE_DEBUG")
    app.run(host=host, port=port, debug=debug)
