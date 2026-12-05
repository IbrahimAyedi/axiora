import os
from functools import wraps
from urllib.parse import urlsplit
from flask import current_app, g, jsonify, request


def error(code, message, status, retryable=False):
    return jsonify({"success": False, "ok": False, "code": code, "error": message, "retryable": retryable}), status


def _firebase_project():
    return os.getenv("AXIORA_FIREBASE_PROJECT_ID") or os.getenv("GOOGLE_CLOUD_PROJECT") or os.getenv("GCLOUD_PROJECT")


def _verify(token):
    test_verifier = current_app.config.get("TEST_TOKEN_VERIFIER")
    if test_verifier is not None and current_app.testing and request.remote_addr in {"127.0.0.1", "::1"}:
        return test_verifier(token)
    emulator = os.getenv("FIREBASE_AUTH_EMULATOR_HOST", "").strip()
    if emulator:
        parsed = urlsplit("//" + emulator)
        if parsed.hostname not in {"127.0.0.1", "localhost", "::1"} or not (_firebase_project() or "").startswith("demo-"):
            raise RuntimeError("Unsafe Firebase emulator configuration.")
    import firebase_admin
    from firebase_admin import auth
    if not firebase_admin._apps:
        firebase_admin.initialize_app(options={"projectId": _firebase_project()})
    return auth.verify_id_token(token, check_revoked=not bool(emulator), clock_skew_seconds=60)


def require_auth(view):
    @wraps(view)
    def wrapped(*args, **kwargs):
        if os.getenv("AXIORA_AI_AUTH_MODE") == "fastify":
            from api.service_auth import verify_service_request
            try:
                g.document_ai_identity = verify_service_request("document-ai", "DOCUMENT_AI_SERVICE_KEY")
            except Exception:
                return error("INVALID_TOKEN", "Invalid service authorization.", 401)
            return view(*args, **kwargs)
        header = request.headers.get("Authorization", "").strip().split()
        if len(header) != 2 or header[0].lower() != "bearer":
            return error("MISSING_TOKEN", "Authentication required.", 401)
        try:
            identity = _verify(header[1])
        except Exception:
            return error("INVALID_TOKEN", "Invalid or expired token.", 401)
        if not isinstance(identity, dict) or not identity.get("uid"):
            return error("INVALID_TOKEN", "Invalid or expired token.", 401)
        if os.getenv("AXIORA_REQUIRE_VERIFIED_EMAIL", "true").lower() in {"1", "true", "yes", "on"} and identity.get("email_verified") is not True:
            return error("EMAIL_NOT_VERIFIED", "Email verification required.", 403)
        return view(*args, **kwargs)
    return wrapped
