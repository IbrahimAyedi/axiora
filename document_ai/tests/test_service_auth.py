import base64
import hashlib
import hmac
import json
import time
import uuid
import pytest
from flask import Flask
from api.service_auth import verify_service_request


def signed(key, audience, **overrides):
    now = int(time.time())
    claims = dict(aud=audience, sub="owner", iat=now, exp=now + 30,
                  jti=uuid.uuid4().hex, method="POST", path="/test",
                  sha256=hashlib.sha256(b"image").hexdigest())
    claims.update(overrides)
    payload = base64.urlsafe_b64encode(json.dumps(claims).encode()).decode().rstrip("=")
    signature = base64.urlsafe_b64encode(hmac.new(key.encode(), payload.encode(), hashlib.sha256).digest()).decode().rstrip("=")
    return payload + "." + signature


@pytest.mark.parametrize("audience,key_env", [("document-ai", "DOCUMENT_AI_SERVICE_KEY"), ("damage-ai", "DAMAGE_AI_SERVICE_KEY")])
def test_service_request_requires_signature_body_peer_and_fresh_nonce(monkeypatch, audience, key_env):
    monkeypatch.setenv(key_env, "k" * 32)
    app = Flask(__name__)
    def verify(token, body=b"image", peer="127.0.0.1", path="/test"):
        with app.test_request_context(path, method="POST", data=body,
             headers={"Authorization": "Bearer " + token}, environ_base={"REMOTE_ADDR": peer}):
            return verify_service_request(audience, key_env)
    token = signed("k" * 32, audience)
    assert verify(token) == {"uid": "owner", "session_sha256": None}
    with pytest.raises(ValueError): verify(token)  # replay
    for changes in [dict(aud="wrong"), dict(sub="../other"), dict(iat=0, exp=1),
                    dict(exp=int(time.time())+300), dict(method="GET"), dict(path="/other")]:
        with pytest.raises(ValueError): verify(signed("k" * 32, audience, **changes))
    with pytest.raises(ValueError): verify(signed("x" * 32, audience))
    with pytest.raises(ValueError): verify(signed("k" * 32, audience), body=b"tamper")
    with pytest.raises(ValueError): verify(signed("k" * 32, audience), peer="203.0.113.1")
    with pytest.raises(ValueError): verify(signed("k" * 32, audience), path="/test?uid=forged")
    monkeypatch.delenv(key_env)
    with pytest.raises(ValueError): verify(signed("k" * 32, audience))
