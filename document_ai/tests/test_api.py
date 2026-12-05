import io
import os
from PIL import Image

os.environ.setdefault("AXIORA_REQUIRE_VERIFIED_EMAIL", "true")
from app import create_app
from schemas import FIELD_NAMES


def image_bytes():
    out = io.BytesIO()
    Image.new("RGB", (640, 400), "white").save(out, "JPEG")
    return out.getvalue()


def model_result(document_type="insurance"):
    fields = {name: None for name in FIELD_NAMES}
    if document_type == "insurance":
        fields.update(companyName="TEST ASSURANCE", contractNumber="P-123", startDate="2026-01-01", endDate="2026-12-31")
    elif document_type == "driving_license":
        fields.update(firstName="TEST", lastName="USER", fullName="TEST USER", licenseNumber="01/123456")
    else:
        fields.update(plateNumber="100 TU 200", brand="TEST", model="X", vin="WVWZZZ1JZXW000001")
    return {"document_type": document_type, "fields": fields, "raw_visible_fields": {}, "confidence": 0.8, "image_truncated": False, "warnings": []}


class FakeProvider:
    def __init__(self, result): self.result = result
    def extract(self, *_args): return self.result


def client(result=None):
    app = create_app({"TESTING": True, "TEST_TOKEN_VERIFIER": lambda token: {"uid": "qa", "email_verified": token == "ok"}, "OPENROUTER_CLIENT": FakeProvider(result or model_result())})
    return app.test_client()


def test_health_is_public_and_reports_model(monkeypatch):
    monkeypatch.setenv("OPENROUTER_API_KEY", "configured-for-test")
    body = client().get("/api/documents/health").get_json()
    assert body["ok"] is True and body["service"] == "ocr"
    assert body["model"] == "nvidia/nemotron-3.5-super-vl:free"


def test_extract_requires_verified_bearer():
    assert client().post("/api/documents/extract").status_code == 401
    response = client().post("/api/documents/extract", headers={"Authorization": "Bearer no"})
    assert response.status_code == 403


def test_all_document_families_are_structured():
    for kind in ("driving_license", "insurance", "vehicle_registration"):
        response = client(model_result(kind)).post("/api/documents/extract", headers={"Authorization": "Bearer ok"}, data={"document_type": kind, "image": (io.BytesIO(image_bytes()), "document.jpg")})
        assert response.status_code == 200
        body = response.get_json()
        assert body["success"] is True and body["document_type"] == kind
        assert body["engine"] == "nemotron-3.5-super-vl"


def test_client_type_is_only_guidance_and_mismatch_is_rejected():
    response = client(model_result("insurance")).post("/api/documents/extract", headers={"Authorization": "Bearer ok"}, data={"document_type": "driving_license", "image": (io.BytesIO(image_bytes()), "document.jpg")})
    assert response.status_code == 422
    assert response.get_json()["code"] == "DOCUMENT_TYPE_MISMATCH"


def test_unusable_image_is_controlled():
    response = client().post("/api/documents/extract", headers={"Authorization": "Bearer ok"}, data={"document_type": "insurance", "image": (io.BytesIO(b"bad"), "bad.jpg")})
    assert response.status_code == 422
    assert response.get_json()["code"] == "UNPROCESSABLE_IMAGE"


def test_demo_blocks_unapproved_image_before_provider(monkeypatch):
    monkeypatch.setenv("DOCUMENT_AI_SYNTHETIC_ONLY", "1")
    response = client().post(
        "/api/documents/extract", headers={"Authorization": "Bearer ok"},
        data={"document_type": "insurance", "image": (io.BytesIO(image_bytes()), "synthetic.jpg")},
    )
    assert response.status_code == 422
    assert response.get_json()["code"] == "SYNTHETIC_DOCUMENT_REQUIRED"


def test_dates_are_normalized_and_invalid_dates_are_null():
    result = model_result()
    result["fields"].update(startDate="01/02/2026", endDate="31/02/2027")
    body = _extract(result)
    assert body["fields"]["startDate"] == "2026-02-01"
    assert body["fields"]["endDate"] is None


def test_vision_response_schemas_keep_document_roles_distinct():
    from schemas import document_response_format

    def fields(kind):
        return document_response_format(kind)["json_schema"]["schema"]["properties"]["fields"]

    permit, vehicle, insurance = map(fields, ("driving_license", "vehicle_registration", "insurance"))
    assert "licenseNumber" in permit["required"] and "ownerName" not in permit["properties"]
    assert "ownerName" in vehicle["required"] and "insuredFullName" not in vehicle["properties"]
    assert {"contractNumber", "attestationNumber", "insuredFullName"} <= set(insurance["required"])
    assert "ownerName" not in insurance["properties"]
    assert insurance["properties"]["insuredFullName"]["type"] == ["string", "null"]


def _extract(result):
    return client(result).post("/api/documents/extract", headers={"Authorization": "Bearer ok"}, data={"document_type": "insurance", "image": (io.BytesIO(image_bytes()), "document.jpg")}).get_json()


def test_insurer_is_canonicalized_case_insensitively():
    result = model_result()
    result["fields"]["companyName"] = "  ctama "
    body = _extract(result)
    assert body["fields"]["companyName"] == "CTAMA"
    assert body["insurance_company"] == {"raw": "ctama", "canonical": "CTAMA", "review_required": False}


def test_minor_ocr_insurer_variant_is_canonicalized():
    result = model_result()
    result["fields"]["companyName"] = "CATAMA"
    body = _extract(result)
    assert body["fields"]["companyName"] == "CTAMA"
    assert body["review_required"] is False


def test_unknown_insurer_is_preserved_for_manual_review():
    result = model_result()
    result["fields"]["companyName"] = "Assureur Exemple Nord"
    body = _extract(result)
    assert body["fields"]["companyName"] == "Assureur Exemple Nord"
    assert body["insurance_company"]["canonical"] is None
    assert body["insurance_company"]["review_required"] is True
    assert "unrecognized_insurance_company" in body["warnings"]


def test_intermediary_is_not_used_as_insurer():
    result = model_result()
    result["fields"].update(companyName="Agence Centrale", agency="Agence Centrale")
    body = _extract(result)
    assert body["fields"]["companyName"] is None
    assert "insurer_confused_with_intermediary" in body["warnings"]


def test_visible_insured_name_alias_maps_to_current_schema():
    result = model_result()
    result["fields"]["insuredFullName"] = None
    result["raw_visible_fields"] = {"Nom et Prénom / Raison Sociale": "PERSONNE TEST"}
    body = _extract(result)
    assert body["fields"]["insuredFullName"] == "PERSONNE TEST"


def test_structured_response_remains_flutter_compatible():
    body = _extract(model_result())
    assert isinstance(body["fields"], dict)
    assert set(FIELD_NAMES).issubset(body["fields"])
    assert body["fields"]["contractNumber"] == body["fields"]["insuranceNumber"]


def test_vehicle_registration_uploaded_as_permis_is_rejected():
    response = client(model_result("vehicle_registration")).post(
        "/api/documents/extract",
        headers={"Authorization": "Bearer ok"},
        data={"document_type": "driving_license", "image": (io.BytesIO(image_bytes()), "document.jpg")},
    )
    assert response.status_code == 422
    assert response.get_json()["code"] == "DOCUMENT_TYPE_MISMATCH"


def test_permis_mapping_separates_names_location_cin_and_licence_number():
    result = model_result("driving_license")
    result["fields"].update(
        firstName="PERSONNE VILLE",
        lastName="TEST VILLE",
        fullName="PERSONNE TEST VILLE",
        birthPlace="VILLE",
        nationalId="12 345 678",
        licenseNumber="01/999999",
        dateOfBirth="1990-01-01",
        issueDate="2020-02-03",
        expiryDate="2030-02-03",
        category="B",
    )
    response = client(result).post(
        "/api/documents/extract",
        headers={"Authorization": "Bearer ok"},
        data={"document_type": "driving_license", "image": (io.BytesIO(image_bytes()), "document.jpg")},
    )
    assert response.status_code == 200
    fields = response.get_json()["fields"]
    assert fields["firstName"] == "PERSONNE"
    assert fields["lastName"] == "TEST"
    assert fields["fullName"] == "PERSONNE TEST"
    assert fields["birthPlace"] == "VILLE"
    assert fields["nationalId"] == "12345678"
    assert fields["licenseNumber"] == "01/999999"
    assert fields["issueDate"] == "2020-02-03"
    assert fields["expiryDate"] == "2030-02-03"
    assert fields["category"] == "B"


def test_cin_cannot_be_reused_as_licence_number():
    result = model_result("driving_license")
    result["fields"].update(nationalId="12345678", licenseNumber="12345678")
    response = client(result).post(
        "/api/documents/extract",
        headers={"Authorization": "Bearer ok"},
        data={"document_type": "driving_license", "image": (io.BytesIO(image_bytes()), "document.jpg")},
    )
    assert response.status_code == 200
    body = response.get_json()
    assert body["fields"]["nationalId"] == "12345678"
    assert body["fields"]["licenseNumber"] is None
    assert "license_number_confused_with_national_id" in body["warnings"]


def test_fastify_mode_extracts_without_firebase_and_binds_multipart_body(monkeypatch):
    import hashlib
    from pathlib import Path
    from werkzeug.test import EnvironBuilder
    from test_service_auth import signed
    monkeypatch.setenv("AXIORA_AI_AUTH_MODE", "fastify")
    monkeypatch.setenv("DOCUMENT_AI_SERVICE_KEY", "k" * 32)
    monkeypatch.setattr("api.auth._verify", lambda token: (_ for _ in ()).throw(AssertionError("Firebase must not be called")))
    fixture = Path(__file__).resolve().parents[2] / "smart_constat/test/fixtures/synthetic_insurance_document.jpg"
    env = EnvironBuilder(path="/api/documents/extract", method="POST", data={
        "document_type": "insurance", "image": (io.BytesIO(fixture.read_bytes()), "test.jpg")}).get_environ()
    body = env["wsgi.input"].read()
    token = signed("k" * 32, "document-ai", path="/api/documents/extract", sha256=hashlib.sha256(body).hexdigest())
    c = client()
    response = c.post("/api/documents/extract", data=body, content_type=env["CONTENT_TYPE"],
                      headers={"Authorization": "Bearer " + token})
    assert response.status_code == 200
    assert response.get_json()["document_type"] == "insurance"
    assert c.post("/api/documents/extract", headers={"Authorization": "Bearer ok"}).status_code == 401
