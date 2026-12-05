# AXIORA Document AI

Direct image-to-JSON extraction for Tunisian driving licences, insurance certificates, and vehicle registration documents. The service listens on port `5050`, authenticates AXIORA Firebase bearer tokens, and calls the pinned OpenRouter model `nvidia/nemotron-3.5-super-vl:free`. Flutter never receives the OpenRouter key.

## Local setup

1. Create `.venv` and install `requirements.txt`.
2. Copy `.env.example` to `.env` and set `OPENROUTER_API_KEY` privately.
3. Run `.venv/Scripts/python.exe app.py`.

`GET /api/documents/health` is public liveness. `POST /api/documents/extract` requires a verified Firebase bearer token and multipart fields `image` plus optional expected `document_type` (`driving_license`, `insurance`, or `vehicle_registration`). The expected type is guidance only; the server rejects a detected mismatch.

## Privacy

The free OpenRouter/NVIDIA endpoint is suitable only for the university PFA/demo with authorized synthetic or redacted samples. Do not upload confidential personal documents. A production deployment requires a privacy-appropriate contracted provider or a self-hosted model. The backend sends only the normalized document image and the minimal extraction prompt/schema; it never forwards Firebase tokens, passwords, credentials, profiles, or accident records.

There is no PaddleOCR, ML Kit, raw-text OCR, or alternate-model fallback in this service. Provider failures return explicit retryable errors and never switch models silently.
