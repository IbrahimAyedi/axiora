"""Fastify-only service authentication. Never trusts client-supplied identities.

Keys stay in service/backend environment, never Flutter or Angular. Local transport
is restricted to direct loopback; deployments beyond one host require TLS design.
"""
import base64
import hashlib
import hmac
import json
import os
import re
import threading
import time
from flask import request

_seen = {}
_lock = threading.Lock()


def verify_service_request(audience, key_env):
    key = os.getenv(key_env, "")
    if len(key) < 32:
        raise ValueError("Service authentication not configured")
    if request.remote_addr not in {"127.0.0.1", "::1"}:
        raise ValueError("Service peer denied")
    header = request.headers.get("Authorization", "")
    if not header.startswith("Bearer ") or len(header) > 4096:
        raise ValueError("Invalid service authorization")
    token = header[7:]
    payload, signature = token.split(".")
    if not re.fullmatch(r"[A-Za-z0-9_-]+", payload) or not re.fullmatch(r"[A-Za-z0-9_-]{43}", signature):
        raise ValueError("Invalid service token")
    expected = base64.urlsafe_b64encode(hmac.new(key.encode(), payload.encode(), hashlib.sha256).digest()).decode().rstrip("=")
    if not hmac.compare_digest(signature, expected):
        raise ValueError("Invalid service signature")
    claims = json.loads(base64.urlsafe_b64decode(payload + "=" * (-len(payload) % 4)))
    now = int(time.time())
    if (claims.get("aud") != audience
            or not isinstance(claims.get("sub"), str)
            or not re.fullmatch(r"[A-Za-z0-9_-]{1,128}", claims["sub"])
            or type(claims.get("iat")) is not int or type(claims.get("exp")) is not int
            or not now - 35 <= claims["iat"] <= now + 5
            or not now <= claims["exp"] <= claims["iat"] + 30
            or claims.get("method") != request.method
            or claims.get("path") != request.path
            or request.query_string
            or claims.get("sha256") != hashlib.sha256(request.get_data(cache=True)).hexdigest()
            or not isinstance(claims.get("jti"), str)
            or not re.fullmatch(r"[A-Za-z0-9_-]{16,128}", claims["jti"])):
        raise ValueError("Invalid service claims")
    with _lock:
        for nonce, expiry in list(_seen.items()):
            if expiry < now:
                del _seen[nonce]
        if claims["jti"] in _seen or len(_seen) >= 10000:
            raise ValueError("Service replay denied")
        _seen[claims["jti"]] = claims["exp"]
    return {"uid": claims["sub"], "session_sha256": claims.get("session_sha256")}
