import hashlib
import io

from werkzeug.test import EnvironBuilder

from test_api import client, image_bytes
from test_service_auth import signed


def test_only_reviewed_photo_for_owner_and_type_reaches_free_provider(monkeypatch):
    raw = image_bytes()
    monkeypatch.setenv("AXIORA_AI_AUTH_MODE", "fastify")
    monkeypatch.setenv("DOCUMENT_AI_SERVICE_KEY", "k" * 32)
    monkeypatch.setenv("DOCUMENT_AI_SYNTHETIC_ONLY", "true")
    monkeypatch.setenv("DOCUMENT_AI_SYNTHETIC_PHOTO_UID", "owner")
    monkeypatch.setenv("DOCUMENT_AI_SYNTHETIC_PHOTO_SESSION_SHA256", "a" * 64)
    monkeypatch.setenv("DOCUMENT_AI_SYNTHETIC_PHOTO_TYPE", "insurance")
    monkeypatch.setenv("DOCUMENT_AI_SYNTHETIC_PHOTO_SHA256", hashlib.sha256(raw).hexdigest())
    c = client()

    def send(data=raw, kind="insurance", uid="owner", consent="synthetic-free-v1", session="a" * 64):
        form = {"document_type": kind, "image": (io.BytesIO(data), "synthetic.jpg")}
        if consent is not None:
            form["external_demo_consent"] = consent
        env = EnvironBuilder(path="/api/documents/extract", method="POST", data=form).get_environ()
        body = env["wsgi.input"].read()
        token = signed("k" * 32, "document-ai", sub=uid,
                       path="/api/documents/extract", sha256=hashlib.sha256(body).hexdigest(),
                       session_sha256=session)
        return c.post("/api/documents/extract", data=body, content_type=env["CONTENT_TYPE"],
                      headers={"Authorization": "Bearer " + token})

    for rejected in [
        send(data=raw + b"changed"), send(kind="vehicle_registration"),
        send(uid="other"), send(consent=None), send(consent="deepinfra-v1"),
        send(session="b" * 64),
    ]:
        assert rejected.status_code == 422
    monkeypatch.setenv("OPENROUTER_MODEL", "paid/model")
    assert send().status_code == 503
    monkeypatch.setenv("OPENROUTER_MODEL", "nvidia/nemotron-3.5-super-vl:free")
    assert send().status_code == 200
    assert send().status_code == 422
