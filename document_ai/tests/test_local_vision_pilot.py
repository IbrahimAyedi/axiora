import hashlib
import io
from pathlib import Path

import pytest
from werkzeug.test import EnvironBuilder

from app import create_app
from extraction.local_vision import FIELDS, LocalVisionClient, LOCAL_ENGINE
from test_service_auth import signed


VIN = "VF1ABCD3141592650"
FIXTURE = (
    Path(__file__).resolve().parents[2]
    / "smart_constat/test/fixtures/synthetic_insurance_document.jpg"
)


@pytest.mark.parametrize(("verified_label", "verified_value", "expected"), [
    ("N° Série", VIN, VIN),
    ("N° Série", "VF1ABCD3141592651", None),
    (None, None, None),
    ("N° contrat", VIN, None),
])
def test_insurance_requires_independent_evidence_for_vin(monkeypatch, verified_label, verified_value, expected):
    responses = iter([
        {"document_type": "insurance", "image_truncated": False, "fields": {
            **dict.fromkeys(FIELDS["insurance"]), "vehicleSerialNumber": VIN,
        }},
        {
            "vehicleSerialNumber": {"label": verified_label, "value": verified_value},
            "vehicleRegistration": {"label": None, "value": None},
            "contractNumber": {"label": None, "value": None},
        },
    ])
    client = LocalVisionClient()
    monkeypatch.setattr(client, "_chat", lambda *_: next(responses))
    result = client.extract(b"fixture", "insurance")
    assert result["fields"]["vehicleSerialNumber"] == expected
    assert ("unverified_identifier:vehicleSerialNumber" in result["warnings"]) == (expected is None)


def test_local_declaration_fails_closed_with_or_without_pilot(monkeypatch):
    monkeypatch.setenv("AXIORA_AI_AUTH_MODE", "fastify")
    key = "local-pilot-fixture-key".ljust(32, "-")
    monkeypatch.setenv("DOCUMENT_AI_SERVICE_KEY", key)

    class LocalClient:
        def extract(self, image, expected):
            from schemas import FIELD_NAMES
            assert image and expected == "insurance"
            return {"document_type": expected, "fields": {
                **dict.fromkeys(FIELD_NAMES), "companyName": "Compagnie fictive",
            }, "raw_visible_fields": {}, "image_truncated": False, "confidence": 0, "warnings": []}

    client = create_app({"TESTING": True, "LOCAL_VISION_CLIENT": LocalClient()}).test_client()
    monkeypatch.setattr("api.routes.OpenRouterClient", lambda: pytest.fail("Called external provider"))

    def post(**fields):
        env = EnvironBuilder(path="/api/documents/extract", method="POST", data={
            "document_type": "insurance", "image": (io.BytesIO(FIXTURE.read_bytes()), "test.jpg"), **fields,
        }).get_environ()
        body = env["wsgi.input"].read()
        token = signed(key, "document-ai", path="/api/documents/extract", sha256=hashlib.sha256(body).hexdigest())
        return client.post("/api/documents/extract", data=body, content_type=env["CONTENT_TYPE"],
                           headers={"Authorization": "Bearer " + token})

    monkeypatch.delenv("DOCUMENT_AI_LOCAL_VISION_PILOT", raising=False)
    assert post(local_vision_only="1").json["code"] == "LOCAL_VISION_NOT_ENABLED"
    monkeypatch.setenv("DOCUMENT_AI_LOCAL_VISION_PILOT", "1")
    assert post().json["code"] == "LOCAL_VISION_REQUIRED"
    assert post(local_vision_only="1", external_demo_consent="synthetic-free-v1").status_code == 422
    result = post(local_vision_only="1")
    assert result.status_code == 200
    assert result.json["engine"] == LOCAL_ENGINE
    assert "confidence" not in result.json
