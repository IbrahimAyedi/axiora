"""Synthetic provider responses only: no documents or external AI calls."""
import io

import pytest

from test_api import client, image_bytes, model_result


@pytest.mark.parametrize("number", ["87654321", "00123456", "01/999999"])
def test_distinct_license_number_survives_api_normalization(number):
    result = model_result("driving_license")
    result["fields"].update(nationalId="12345678", licenseNumber=number)
    response = client(result).post(
        "/api/documents/extract",
        headers={"Authorization": "Bearer ok"},
        data={"document_type": "driving_license",
              "image": (io.BytesIO(image_bytes()), "synthetic.jpg")},
    )
    assert response.status_code == 200
    body = response.get_json()
    assert body["fields"]["licenseNumber"] == number
    assert "missing_required:licenseNumber" not in body["warnings"]


@pytest.mark.parametrize("number", ["12345678", "12/345678", None])
def test_cin_collision_or_unreadable_license_stays_empty(number):
    from extraction.validation import validate_and_normalize

    result = model_result("driving_license")
    result["fields"].update(nationalId="12345678", licenseNumber=number)
    body = validate_and_normalize(result, "driving_license")
    assert body["fields"]["licenseNumber"] is None
    assert "missing_required:licenseNumber" in body["warnings"]
    assert body["review_required"] is True


def test_license_number_does_not_require_a_visible_cin():
    from extraction.validation import validate_and_normalize

    result = model_result("driving_license")
    result["fields"].update(nationalId=None, licenseNumber="00123456")
    assert validate_and_normalize(result)["fields"]["licenseNumber"] == "00123456"
