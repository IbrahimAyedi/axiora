"""Panel-aware indicative TND estimates using preserved AXIORA prototype data.

Optional market price API; no model-generated prices. One repair scope per panel instance;
distinct unassigned regions are separate provisional scopes requiring inspection.
Ranges are scenarios from existing prices/rules, not statistical confidence bounds.
"""
import csv
import json
from pathlib import Path
from .vehicle import normalize_vehicle_make
from .live_pricing import search_part_prices

ROOT = Path(__file__).resolve().parents[1]
RULES = json.loads((ROOT/'estimator/repair_rules.json').read_text(encoding='utf-8'))
LEVEL = {'faible':'bas','moyenne':'moyenne','élevée':'haut'}
PRICES = list(csv.DictReader((ROOT/'data/parts_prices.csv').open(encoding='utf-8')))

def part_category(panel, kind):
    p = panel.lower().replace('_',' ')
    if kind == 'tire_flat': return 'pneu'
    if kind == 'lamp_broken':
        if 'headlight' in p or 'headlamp' in p: return 'phare'
        return None  # front headlight prices must not be reused for a tail lamp
    if kind == 'glass_shatter':
        if 'windshield' in p or 'windscreen' in p: return 'pare-brise'
        if 'window' in p or 'glass' in p: return 'vitre'
    if kind == 'crack' and 'bumper' in p: return 'pare-chocs'
    return None

def price_range(category, vehicle):
    if not category: return None, []

    live_rows = search_part_prices(vehicle, category)

    sellers = {
        row["source"].strip().casefold()
        for row in live_rows
    }

    if len(sellers) >= 2:
        prices = [row["price_tnd"] for row in live_rows]
        return dict(min=min(prices), max=max(prices)), live_rows

    candidates = [r for r in PRICES if r['part_category']==category
                  and r['make'].casefold() in ('any',normalize_vehicle_make(vehicle.get('make')).casefold())
                  and r['model'].casefold() in ('any',str(vehicle.get('model','Any')).casefold())
                  and r['year'].casefold() in ('any',str(vehicle.get('year','Any')).casefold())]
    exact = [r for r in candidates if r['make'] != 'Any' and r['model'] != 'Any']
    candidates = exact or candidates
    prices = [float(r['price_tnd']) for r in candidates if float(r['price_tnd'])>0]
    return (dict(min=min(prices),max=max(prices)) if prices else None), candidates

def estimate_panel_cost(vehicle, items, region='Tunis'):
    scopes = {}
    for item in items:
        key = item['panel_id'] or ('unassigned-' + item['id'])
        scopes.setdefault(key,[]).append(item)
    estimates=[]
    for key, findings in scopes.items():
        highest = max(findings,key=lambda f: {'faible':1,'moyenne':2,'élevée':3}[f['severity']])
        severity=highest['severity']; panel=highest['panel']; warnings=[]
        kinds = sorted({f['class_name'] for f in findings})
        destructive = any(k in {'lamp_broken','glass_shatter','tire_flat'} for k in kinds)
        replacement = destructive or ('crack' in kinds and severity=='élevée')
        action = 'replace' if replacement else 'repair'
        options = {}
        # Choose maximum labor/paint for the panel; do not sum each detection.
        categories = sorted({c for k in kinds for c in [part_category(panel,k)] if c})
        category = categories[0] if len(categories)==1 else None
        part, rows = price_range(category,vehicle) if replacement else (None,[])
        live_price = bool(rows) and all(
            row.get("provider") == "SerpAPI" for row in rows
        )

        if live_price:
            warnings.append(
                "Prix indicatifs du marche francais convertis en TND. "
                "Compatibilite, cote, equipement et reference OEM a confirmer. "
                "Transport et droits de douane non inclus."
            )

        missing_part = replacement and part is None
        if missing_part: warnings.append('Replacement part price unavailable; amount excludes the part and is incomplete.')
        if panel=='unassigned': warnings.append('Panel unassigned; provisional repair scope requires manual inspection.')
        if any(f['review_required'] for f in findings): warnings.append('Model finding/association requires human review.')
        for level in ['bas','moyenne','haut']:
            labor=max(RULES[k]['labor'][level] for k in kinds)
            paint=0 if destructive else max(RULES[k]['paint'][level] for k in kinds)
            part_cost = 0
            if part:
                part_cost = part['min'] if level=='bas' else part['max'] if level=='haut' else (part['min']+part['max'])/2
            options[level]=dict(labor=labor,paint=paint,parts=round(part_cost,2),total=round(labor+paint+part_cost,2))
        estimate = dict(panel=panel,panel_id=highest['panel_id'],damage_types=kinds,damage_item_ids=[f['id'] for f in findings],
                        severity=severity,action=action,recommended_level=LEVEL[severity],options=options,
                        recommended=options[LEVEL[severity]],min=options['bas']['total'],max=options['haut']['total'],
                        complete=not missing_part,data_source=(
                            'serpapi_frankfurter_market'
                            if live_price else
                            'manual_prototype_csv'
                            if rows else
                            'prototype_repair_rules'
                        ),
                        price_provenance=[
                            dict(r) if live_price else
                            dict(source=r['source'],
                                 part_name=r['part_name'],
                                 price_tnd=float(r['price_tnd']))
                            for r in rows
                        ],
                        warnings=warnings)
        for finding in findings:
            finding['cost_scope_id']=key
            finding['cost_information']=dict(shared_panel_scope=True,min=estimate['min'],max=estimate['max'],action=action,complete=not missing_part)
        estimates.append(estimate)
    total_min=round(sum(e['min'] for e in estimates),2); total_max=round(sum(e['max'] for e in estimates),2)
    total=round(sum(e['recommended']['total'] for e in estimates),2)
    return dict(currency='TND',indicative=True,complete=all(e['complete'] for e in estimates),vehicle=vehicle,region=region,
                estimations=estimates,min=total_min,max=total_max,recommended_total=total,
                warning='Estimation indicative de prototype, non contractuelle. Validation par un professionnel requise. Les montants incomplets excluent les pièces sans prix.',
                pricing_basis=(
                    'Indicative market prices where available; '
                    'prototype labor/paint rules and local fallback.'
                    if any(e['data_source'] == 'serpapi_frankfurter_market'
                           for e in estimates)
                    else 'Preserved AXIORA manual prototype prices and labor/paint rules; no live market quote.'
                ))
