# -*- coding: utf-8 -*-
"""Axiora Part 6 security foundation for the damage-detection API.

Provides:
- Firebase ID token bearer authentication (firebase-admin, Application Default
  Credentials or GOOGLE_APPLICATION_CREDENTIALS / AXIORA_FIREBASE_CREDENTIALS).
- A strictly-limited test-mode verifier injection hook (default OFF).
- A stable JSON error envelope compatible with the historical
  {"success", "error", "code"} contract, extended with "ok" and "request_id".
- A thread-safe sliding-window rate limiter and an admission gate for
  bounded concurrency.

No raw tokens, PII, or filesystem paths are ever logged here.
"""

import hashlib
import os
import threading
import time
from collections import deque
from functools import wraps
from uuid import uuid4

from flask import current_app, g, jsonify, request

TEST_MODE_ENV = "AXIORA_AUTH_TEST_MODE"
CREDENTIALS_ENV_VARS = ("GOOGLE_APPLICATION_CREDENTIALS", "AXIORA_FIREBASE_CREDENTIALS")


class AuthError(Exception):
    """Authentication failure carrying a stable machine-readable code."""

    def __init__(self, code, message, status=401):
        super().__init__(message)
        self.code = code
        self.message = message
        self.status = status


def env_bool(name, default=False):
    value = os.getenv(name)
    if value in (None, ""):
        return default
    return value.strip().lower() in {"1", "true", "yes", "on"}


def env_int(name, default):
    try:
        return int(os.getenv(name, str(default)))
    except (TypeError, ValueError):
        return default


def uid_hash(uid):
    """Stable truncated hash of a verified UID for privacy-safe logging."""
    return hashlib.sha256(str(uid).encode("utf-8")).hexdigest()[:12]


# ---------------------------------------------------------------------------
# Test-mode verifier injection
# ---------------------------------------------------------------------------

_test_verifier = None
_test_verifier_lock = threading.Lock()


def install_test_verifier(verifier):
    """Install a fake token verifier for unit/security tests ONLY.

    Refuses unless ALL of the following hold:
      - env AXIORA_AUTH_TEST_MODE is EXACTLY the string "1" (no fuzzy truthy
        parsing), and
      - a Flask application context exists whose config has TESTING=True,
        and
      - the call is NOT made inside a request context.

    While installed, EVERY authenticated request independently re-verifies
    that its DIRECT peer address is loopback (see authenticate_request);
    forwarded headers are never trusted for that check. Production
    configuration must never enable this.
    """
    if os.getenv(TEST_MODE_ENV) != "1":
        raise RuntimeError(
            "Test verifier injection refused: %s must be exactly '1'" % TEST_MODE_ENV
        )
    import flask

    if flask.has_request_context():
        raise RuntimeError(
            "Test verifier injection refused: inside a request context"
        )
    if not flask.has_app_context():
        raise RuntimeError(
            "Test verifier injection refused: no Flask application context"
        )
    if flask.current_app.config.get("TESTING") is not True:
        raise RuntimeError(
            "Test verifier injection refused: app.config['TESTING'] is not True"
        )
    with _test_verifier_lock:
        globals()["_test_verifier"] = verifier


def clear_test_verifier():
    with _test_verifier_lock:
        globals()["_test_verifier"] = None


# ---------------------------------------------------------------------------
# Firebase verifier (lazy; firebase_admin imported only when actually needed)
# ---------------------------------------------------------------------------

class FirebaseVerifier:
    def __init__(self):
        self._initialized = False
        self._verify = None

    def _ensure_initialized(self):
        if self._initialized:
            return
        import firebase_admin
        from firebase_admin import auth as fb_auth

        project_id = next((os.getenv(name, '').strip() for name in (
            'AXIORA_FIREBASE_PROJECT_ID', 'GOOGLE_CLOUD_PROJECT', 'GCLOUD_PROJECT'
        ) if os.getenv(name, '').strip()), None)
        explicit_path = next(
            (os.getenv(name) for name in CREDENTIALS_ENV_VARS if os.getenv(name)),
            None,
        )
        try:
            app = firebase_admin.get_app()
        except ValueError:
            options = {'projectId': project_id} if project_id else None
            if explicit_path:
                from firebase_admin import credentials
                app = firebase_admin.initialize_app(
                    credentials.Certificate(explicit_path), options=options)
            else:
                app = firebase_admin.initialize_app(options=options)
        if not app.project_id:
            raise RuntimeError('Firebase project ID is not configured')
        if project_id and app.project_id != project_id:
            raise RuntimeError('Firebase project configuration mismatch')
        self._verify = fb_auth.verify_id_token
        self._initialized = True

    def verify(self, token):
        self._ensure_initialized()
        return self._verify(token, check_revoked=True, clock_skew_seconds=60)


_verifier = None
_verifier_lock = threading.Lock()


def get_verifier():
    global _verifier
    with _verifier_lock:
        if _verifier is None:
            _verifier = FirebaseVerifier()
        return _verifier


def _token_rejection_reason(exc):
    message = str(exc).lower()
    if 'used too early' in message or 'issued in the future' in message:
        return 'clock_skew'
    if 'audience' in message or 'issuer' in message:
        return 'project_mismatch'
    if 'expired' in message:
        return 'expired'
    if 'revoked' in message:
        return 'revoked'
    return 'invalid_token'


def _is_invalid_token_error(exc):
    names = {
        "InvalidIdTokenError",
        "ExpiredIdTokenError",
        "RevokedIdTokenError",
        "InvalidUserToken",
    }
    return exc.__class__.__name__ in names


def authenticate_request():
    """Validate the Authorization header and return the verified identity.

    UID comes ONLY from the verified token; anything supplied by the client
    in body/form/query is ignored.
    """
    if os.getenv("AXIORA_AI_AUTH_MODE") == "fastify":
        from api.service_auth import verify_service_request
        try:
            return verify_service_request("damage-ai", "DAMAGE_AI_SERVICE_KEY")
        except Exception:
            raise AuthError("INVALID_TOKEN", "Invalid service authorization.", 401)
    header = request.headers.get("Authorization", "")
    if not header.strip():
        raise AuthError("MISSING_TOKEN", "Authentication required.", 401)
    parts = header.strip().split()
    if len(parts) != 2 or parts[0].lower() != "bearer" or not parts[1].strip():
        raise AuthError("MALFORMED_TOKEN", "Invalid authorization header.", 401)

    token = parts[1]

    testing = current_app.config.get("TESTING", False)
    with _test_verifier_lock:
        verifier = _test_verifier
    if verifier is not None:
        if not testing:
            raise AuthError(
                "AUTH_MISCONFIGURED",
                "Test verifier active outside TESTING mode.",
                503,
            )
        # Fail closed BEFORE trusting any fake UID/claims: the DIRECT WSGI
        # peer must be loopback. Forwarded headers (X-Forwarded-For,
        # Forwarded, X-Real-IP, ...) are deliberately ignored for this guard.
        peer = (request.remote_addr or "").strip().lower()
        if peer.startswith("::ffff:"):
            peer = peer[7:]
        if peer not in ("127.0.0.1", "::1", "[::1]", "localhost"):
            raise AuthError("AUTH_PEER_FORBIDDEN", "Forbidden.", 403)
        try:
            decoded = verifier(token)
        except AuthError:
            raise
        except Exception:
            raise AuthError("INVALID_TOKEN", "Invalid or expired token.", 401)
    else:
        try:
            decoded = get_verifier().verify(token)
        except Exception as exc:
            if _is_invalid_token_error(exc):
                current_app.logger.warning(
                    'Auth token rejected (%s, reason=%s)',
                    exc.__class__.__name__, _token_rejection_reason(exc))
                raise AuthError("INVALID_TOKEN", "Invalid or expired token.", 401)
            # Verifier unavailable (missing credentials, network, ...).
            current_app.logger.error("Auth verifier unavailable (%s)", exc.__class__.__name__)
            raise AuthError(
                "AUTH_SERVICE_UNAVAILABLE",
                "Authentication service unavailable.",
                503,
            )

    if not isinstance(decoded, dict) or not decoded.get("uid"):
        raise AuthError("INVALID_TOKEN", "Invalid or expired token.", 401)

    require_verified = current_app.config.get(
        "AXIORA_REQUIRE_VERIFIED_EMAIL",
        env_bool("AXIORA_REQUIRE_VERIFIED_EMAIL", True),
    )
    # Strict policy: when enforcement is enabled the verified token MUST carry
    # email_verified exactly True. A token WITHOUT an email/claim is NOT
    # implicitly verified (missing/false/null all -> 403). UID-only identities
    # require explicitly disabling AXIORA_REQUIRE_VERIFIED_EMAIL; future
    # phone/anonymous authentication must revisit this policy.
    if require_verified and decoded.get("email_verified") is not True:
        raise AuthError("EMAIL_NOT_VERIFIED", "Email verification required.", 403)

    return {
        "uid": decoded["uid"],
        "email": decoded.get("email"),
        "email_verified": decoded.get("email_verified"),
    }


def require_auth(view):
    @wraps(view)
    def wrapper(*args, **kwargs):
        try:
            identity = authenticate_request()
        except AuthError as exc:
            return error_response(exc.code, exc.message, exc.status)
        g.identity = identity
        g.uid = identity["uid"]
        g.uid_hash = uid_hash(identity["uid"])
        return view(*args, **kwargs)

    return wrapper


# ---------------------------------------------------------------------------
# Stable JSON error envelope (backward-compatible with {"success","error"})
# ---------------------------------------------------------------------------

def register_request_id(app_or_bp):
    @app_or_bp.before_request
    def _assign_request_id():
        g.request_id = uuid4().hex


def error_response(code, message, status=400, request_id=None):
    rid = request_id or (g.get("request_id", None) if request else None)
    return (
        jsonify(
            {
                "success": False,
                "ok": False,
                "error": message,
                "code": code,
                "request_id": rid,
            }
        ),
        status,
    )


# ---------------------------------------------------------------------------
# Rate limiting (process-local sliding window)
# ---------------------------------------------------------------------------

class SlidingWindowLimiter:
    """Thread-safe per-key sliding-window limiter.

    NOTE: state is in-memory and per-process. It is sufficient for a single
    instance; horizontally scaled deployments need a shared store (future work).
    """

    def __init__(self):
        self._lock = threading.Lock()
        self._events = {}

    def allow(self, key, max_events, per_seconds=60.0):
        now = time.monotonic()
        window_start = now - per_seconds
        with self._lock:
            bucket = self._events.get(key)
            if bucket is None:
                bucket = deque()
                self._events[key] = bucket
            while bucket and bucket[0] <= window_start:
                bucket.popleft()
            if len(bucket) >= max_events:
                return False
            bucket.append(now)
            return True

    def reset(self):
        with self._lock:
            self._events.clear()


limiter = SlidingWindowLimiter()


def rate_limit_by_uid(default_max, per_seconds=60.0, scope="api", config_key=None):
    """Decorator enforcing a per-UID limit (requires require_auth).

    If config_key is given, the limit is resolved from app config at request
    time (allows environment-configurable and test-adjustable limits).
    """

    def decorator(view):
        @wraps(view)
        def wrapper(*args, **kwargs):
            max_events = default_max
            if config_key:
                try:
                    max_events = int(current_app.config.get(config_key, default_max))
                except (TypeError, ValueError):
                    max_events = default_max
            key = "%s:%s" % (scope, getattr(g, "uid", "anonymous"))
            if not limiter.allow(key, max_events, per_seconds):
                return error_response(
                    "RATE_LIMITED",
                    "Too many requests. Please retry later.",
                    429,
                )
            return view(*args, **kwargs)

        return wrapper

    return decorator


# ---------------------------------------------------------------------------
# Bounded admission control
# ---------------------------------------------------------------------------

class AdmissionRejected(Exception):
    def __init__(self, code, message, status):
        super().__init__(message)
        self.code = code
        self.message = message
        self.status = status


class AdmissionGate:
    """Bounds concurrent heavy work plus the number of waiting requests."""

    def __init__(self, max_concurrent, max_waiting):
        from threading import BoundedSemaphore

        self._sem = BoundedSemaphore(max_concurrent)
        self._lock = threading.Lock()
        self._waiting = 0
        self._max_waiting = max_waiting

    def acquire(self):
        with self._lock:
            if self._waiting >= self._max_waiting:
                raise AdmissionRejected(
                    "SERVER_OVERLOADED",
                    "Server is busy. Please retry later.",
                    429,
                )
            self._waiting += 1
        acquired = self._sem.acquire(blocking=False)
        with self._lock:
            self._waiting -= 1
        if not acquired:
            raise AdmissionRejected(
                "SERVICE_BUSY",
                "Server is busy processing other requests.",
                503,
            )

    def release(self):
        self._sem.release()

    @property
    def waiting(self):
        with self._lock:
            return self._waiting

