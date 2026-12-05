"""Indicative market prices. No full VIN or personal data transmitted."""

import os
import re
import json
import math
import time
import threading
from datetime import datetime, timezone
from urllib.parse import urlencode
from urllib.request import urlopen

CACHE = {}
LOCK = threading.Lock()
TTL = 86400


def get_json(url, params=None):
    if params:
        url += "?" + urlencode(params)
    with urlopen(url, timeout=10) as response:
        return json.loads(response.read().decode("utf-8"))


def filter_products(products, make, model, year, rate):
    rows = []
    seen = set()

    for product in products:
        title = str(product.get("title") or "")
        text = title.casefold()
        price = product.get("extracted_price")
        seller = str(product.get("source") or "")
        currency = str(product.get("price") or "")

        if not re.search(r"\b" + re.escape(make.casefold()) + r"\b", text):
            continue

        if not re.search(r"\b" + re.escape(model.casefold()) + r"\b", text):
            continue

        if not re.search(r"\bphare\s+avant\b", text):
            continue

        if re.search(r"\b(kit|paire|lot|ampoule|support|cache|occasion|coque|couvercle|lentille|boitier|housing|cover|lens)\b", text):
            continue

        if product.get("second_hand_condition"):
            continue

        if re.search(r"\bgauche\b", text) and re.search(r"\bdroit[e]?\b", text):
            continue

        years = [int(y) for y in re.findall(r"\b(?:19|20)\d{2}\b", text)]

        if not years or not min(years) <= year <= max(years):
            continue

        if not isinstance(price, (int, float)) or isinstance(price, bool):
            continue

        if not math.isfinite(price) or price <= 0:
            continue

        if not re.search(r"EUR|\u20ac", currency, re.I):
            continue

        if not seller:
            continue

        identity = (seller.casefold(), text, price)

        if identity in seen:
            continue

        seen.add(identity)

        rows.append({
            "source": seller,
            "part_name": title,
            "price_original": price,
            "currency_original": "EUR",
            "price_tnd": round(price * rate, 2),
            "exchange_rate": rate,
            "source_url": str(product.get("product_link") or ""),
            "market": "France",
            "compatibility": "unverified",
            "provider": "SerpAPI",
        })

    return rows


def search_part_prices(vehicle, category):
    if category != "phare":
        return []

    if os.getenv("AXIORA_LIVE_PRICING") != "1":
        return []

    make = str(vehicle.get("make") or "").strip()
    model = str(vehicle.get("model") or "").strip()

    decoded_model = str(vehicle.get("decoded_model") or "").strip()

    if decoded_model:
        if model.casefold() in ("", "any", "unknown"):
            model = decoded_model
        elif model.casefold() != decoded_model.casefold():
            return []

    year = str(
        vehicle.get("decoded_model_year")
        or vehicle.get("year")
        or ""
    )

    if make.casefold() in ("", "any", "unknown"):
        return []

    if model.casefold() in ("", "any", "unknown"):
        return []

    for value in (make, model):
        if not re.fullmatch(r"[A-Za-z0-9 -]{1,40}", value):
            return []

    if not re.fullmatch(r"(19|20)\d{2}", year):
        return []

    cache_key = (make.casefold(), model.casefold(), year, category)

    with LOCK:
        now = time.monotonic()
        cached = CACHE.get(cache_key)

        if cached and cached[0] > now:
            return cached[1]

        key = os.getenv("SERPAPI_API_KEY")

        if not key:
            return []

        try:
            account = get_json(
                "https://serpapi.com/account.json",
                {"api_key": key}
            )

            if account.get("plan_name") != "Free Plan":
                return []

            if account.get("total_searches_left", 0) < 1:
                return []

            fx = get_json(
                "https://api.frankfurter.dev/v2/rate/EUR/TND"
            )

            rate = float(fx["rate"])

            if not math.isfinite(rate) or rate <= 0:
                return []

            result = get_json(
                "https://serpapi.com/search.json",
                {
                    "engine": "google_shopping",
                    "q": f"phare avant {make} {model} {year}",
                    "gl": "fr",
                    "hl": "fr",
                    "api_key": key,
                }
            )

            rows = filter_products(
                result.get("shopping_results", []),
                make, model, int(year), rate
            )

            collected_at = datetime.now(timezone.utc).isoformat()

            for row in rows:
                row["rate_date"] = fx["date"]
                row["collected_at"] = collected_at

            CACHE[cache_key] = (
                time.monotonic() + (TTL if rows else 300),
                rows
            )

            return rows

        except Exception:
            CACHE[cache_key] = (time.monotonic() + 300, [])
            return []
