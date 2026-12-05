# AXIORA PanelPilot Damage AI

Single active Damage backend: PanelPilot YOLO11m damage detection + YOLO11s-seg panel segmentation, deterministic association, grouping, severity V2 and indicative TND estimation. Research/coursework use only.

## Provenance and weights

Official source: https://huggingface.co/kadireks/PanelPilot_main_repository
Pinned revision: `5a8267d5cd0dc59f4c020c496635ca13de0ac9d4`.
The linked upstream project provides the reference source and attribution. No Gradio UI, detail-shot manual assignment, original Colab paths or retraining code is active.

- `models/damage_best.pt`: 40,502,252 bytes; SHA256 `e92225589376ab0a965ff6d7940eacecae93daa7024eb4e8acb9f4a27089d181`.
- `models/panel_best.pt`: 20,559,844 bytes; SHA256 `deea682aa6d79f455b31e0e02237864d178009816cd3b63b6660135e3943cf8b`.

Models carry the upstream research/coursework restriction and damage-data CarDD license. Test images are four pre-existing AXIORA CarDD test examples; not new benchmark evidence or publicly redistributable photos. See the linked upstream README for limitations and attribution.

## Run and environment

From the service root on Windows:

```powershell
python -m venv .venv
.venv/Scripts/python.exe -m pip install torch==2.4.1 torchvision==0.19.1 --index-url https://download.pytorch.org/whl/cpu
.venv/Scripts/python.exe -m pip install -r requirements.txt
Copy-Item .env.example .env
.venv/Scripts/python.exe app.py
```

The delivery environment is independent Python 3.8.10 / torch 2.4.1+cpu / ultralytics 8.4.39. It was populated by copying compatible installed Damage packages into a freshly created venv, then installing pytest; no runtime path points to the removed service. `pip check` passes; `requirements-lock.txt` records versions. Python 3.8 is EOL; avoid unrelated environment upgrades during delivery. Recreate venv after moving to another machine; source/model paths are relative and portable. OCR has a separate unchanged venv.

Shared launcher from the working-copy root: `./Start-Axiora.ps1 -FirebaseMode qa`.
The shared launcher starts this service on 5051 and retains OCR on 5050. Both model overrides (`DAMAGE_MODEL_PATH`, `PANEL_MODEL_PATH`) resolve relative to service root; `DAMAGE_DEVICE=cpu` is default. Explicit CUDA device requires a compatible GPU/PyTorch installation; GPU has not been tested on this machine.

API authentication uses existing Firebase verified-email bearer-token checks unchanged. The launcher injects a complete real or emulator project environment; do not mix project IDs. Real mode uses axiora-01, local QA uses demo-axiora-01 and Auth emulator 127.0.0.1:9099. No production MFA/auth/rules changes are required. Never enable AXIORA_AUTH_TEST_MODE for a server.

## API and result artifacts

`POST /api/predict`, multipart `images` (also image/files/file), optional conf/iou/imgsz and make/model/year/region. Up to four files per request, existing limits/rate limiting/concurrency and decoding guards preserved. Remote URL input is rejected. Health is public liveness; classes/details/results require authentication.

Legacy fields: success, ok, request_id, images_count, damage_detected, total_detections and results[].detections/classes_count/best_confidence_by_class/cost_estimation/annotated_image_url remain. Damage classes retain AXIORA canonical names: dent, scratch, crack, glass_shatter, lamp_broken, tire_flat. Original model names remain on findings; panel keys are normalized snake_case and original names are retained on parts. Added fields include parts, damage_items, severity, severity_reasons, severity_version, estimated_cost and cost_estimate.

Each finding has bounding box, confidence, panel ID/name or explicit unassigned, overlap ratio, panel confidence, coverage, review flag, severity reasons and shared panel cost scope. Overlap is geometry, not a calibrated probability. Panel masks are not serialized as huge arrays.

Outputs are local JPEGs under outputs/results/<random request id>. The returned relative `/api/results/...` URL resolves through the original caller host (Android 10.0.2.2:5051), never server localhost. Fetch using the same Firebase bearer token. Ownership, expiry (24h default), no original-upload retention and failure cleanup are preserved. No Firebase Storage is used. Expired artifacts are lazily purged during successful prediction/results access; no scheduler is installed.

Costs are per image. Root convenience fields describe the first image. Never add estimates across multiple views of the same vehicle automatically: this service cannot identify the same physical panel across independent photos.

## Deterministic association, grouping and severity

Adapted official polygon masks + box/mask overlap. At least 20% box overlap is required; competing matches within 10 percentage points stay unassigned. No nearest-panel or manual detail-shot assignment is used. Secondary touched panels are exposed without fabricating separate repairs.

Group connected same-class findings on the same panel instance using IoU >= .35 or smaller-box containment >= .75; retain separate regions and different panel instances. Group confidence is maximum, never added. Panel coverage is the union of member-box intersections with its visible mask, not a sum of duplicate boxes.

V2 class floors: scratch faible; dent/crack moyenne; broken lamp/shattered glass/flat tire elevee. Coverage >=30% of associated visible panel or >=3 distinct findings on that panel increases one level, capped elevee. >=3 affected panel instances elevates overall severity. No whole-photo-area ratio. Low confidence (<.5), unavailable/ambiguous association or low overlap require review and never downgrade destructive class severity. This is an explainable prototype rule, not a trained severity model or structural safety assessment.

## Indicative estimator

Original AXIORA `repair_rules.json` and all four price/cache CSVs are preserved. Active estimates use the manual prototype prices plus labor/paint rules; historical collected/expired cache data is retained without treating it as current market evidence. No scraper/SerpAPI dependency or key is needed.

One repair scope per detected panel instance: take maximum applicable labor and paint once, price a replacement part once when appropriate, and keep distinct unassigned regions as provisional scopes. Headlight prices are not reused for tail lights. Exact vehicle make/model/year (or explicit generic Any rows) are used; missing replacement prices are excluded with complete=false and a warning. No invented price for an unknown panel. Min/max are prototype price scenarios, not statistical bounds or an official insurance quote. Per-finding costs reference a shared panel scope; do not sum them again.

## Validation

```powershell
.venv/Scripts/python.exe -m pytest tests -q
# Requires already-running local QA Auth emulator; owns 127.0.0.1:5051 during smoke.
.venv/Scripts/python.exe tests/smoke_real.py
```

The real smoke runs both CPU models on four existing images, tests actual authenticated HTTP and protected JPEG access, and writes evidence/inference-smoke.json plus actual response/annotation artifacts. It creates and removes only its own temporary local emulator user. Tests do not change production Firebase. Observed detections are examples only; no accuracy/benchmark claim is made.
