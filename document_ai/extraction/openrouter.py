import base64
import json
import os
import requests
from jsonschema import ValidationError, validate

from config import DEFAULT_MODEL, SERVICE_ROOT, load_env
from schemas import FIELD_NAMES, document_response_format

load_env()


class ProviderError(RuntimeError):
    def __init__(self, code, message, status=503, retryable=True):
        super().__init__(message)
        self.code = code
        self.status = status
        self.retryable = retryable


class OpenRouterClient:
    endpoint = "https://openrouter.ai/api/v1/chat/completions"

    def __init__(self, session=None):
        self.session = session or requests.Session()

    @property
    def model(self):
        return os.getenv("OPENROUTER_MODEL", DEFAULT_MODEL).strip()

    def extract(self, image, mime_type, expected_type=None):
        model = self.model
        if not model.endswith(":free"):
            raise ProviderError("FREE_MODEL_REQUIRED", "Document AI requires a free model.", 503, False)
        key = os.getenv("OPENROUTER_API_KEY", "").strip()
        if not key:
            raise ProviderError("OPENROUTER_NOT_CONFIGURED", "Document AI is not configured.", 503, False)
        prompt = (SERVICE_ROOT / "prompts" / "system.txt").read_text(encoding="utf-8")
        guidance = "Expected client workflow: %s." % (expected_type or "unspecified")
        response_format = document_response_format(expected_type)
        payload = {
            "model": model,
            "messages": [{"role": "user", "content": [
                {"type": "text", "text": prompt + "\n" + guidance},
                {"type": "image_url", "image_url": {"url": "data:%s;base64,%s" % (mime_type, base64.b64encode(image).decode("ascii"))}},
            ]}],
            "response_format": response_format,
            "temperature": 0,
            "max_tokens": 2500,
            "reasoning": {"enabled": False},
            "provider": {"require_parameters": True},
        }
        try:
            response = self.session.post(
                self.endpoint, json=payload,
                headers={"Authorization": "Bearer " + key, "Content-Type": "application/json", "X-Title": "AXIORA PFA Document AI"},
                timeout=(10, int(os.getenv("OPENROUTER_TIMEOUT_S", "120"))),
                allow_redirects=False,
            )
        except requests.Timeout as exc:
            raise ProviderError("PROVIDER_TIMEOUT", "Document provider timed out.", 504, True) from exc
        except requests.RequestException as exc:
            raise ProviderError("PROVIDER_UNAVAILABLE", "Document provider is unavailable.", 503, True) from exc
        if response.status_code == 429:
            raise ProviderError("PROVIDER_RATE_LIMITED", "Document provider rate limit reached.", 429, True)
        if response.status_code >= 500:
            raise ProviderError("PROVIDER_UNAVAILABLE", "Document provider is unavailable.", 503, True)
        if response.status_code != 200:
            raise ProviderError("PROVIDER_REJECTED", "Document provider rejected the request.", 502, False)
        try:
            body = response.json()
            content = body["choices"][0]["message"]["content"]
            if isinstance(content, list):
                content = "".join(part.get("text", "") for part in content if isinstance(part, dict))
            result = json.loads(content) if isinstance(content, str) else content
            validate(result, response_format["json_schema"]["schema"])
            result["fields"] = {**dict.fromkeys(FIELD_NAMES), **result["fields"]}
            return result
        except (ValueError, KeyError, IndexError, TypeError, ValidationError) as exc:
            raise ProviderError("INVALID_MODEL_RESPONSE", "Provider returned invalid structured data.", 502, True) from exc
