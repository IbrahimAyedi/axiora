"""Deterministic V2: class, visible-panel coverage and distinct panel findings.

This is a prototype inspection rule, not a structural/safety diagnosis.
No whole-photo area ratio is used. Confidence only controls review status.
"""
RANK = {'faible': 1, 'moyenne': 2, 'élevée': 3}
BASE = {'dent': 2, 'scratch': 1, 'crack': 2, 'glass_shatter': 3, 'lamp_broken': 3, 'tire_flat': 3}

def assess(items):
    counts = {}
    for item in items:
        if item['panel_id'] is not None:
            counts[item['panel_id']] = counts.get(item['panel_id'], 0) + 1
    for item in items:
        score = BASE.get(item['class_name'], 2)
        reasons = ['damage_type:' + item['class_name']]
        coverage = item.get('panel_area_ratio')
        if coverage is not None and coverage >= 0.30:
            score += 1; reasons.append('visible_panel_coverage>=30%')
        if item['panel_id'] is not None and counts[item['panel_id']] >= 3:
            score += 1; reasons.append('at_least_3_distinct_findings_on_panel')
        item['severity'] = ['faible','moyenne','élevée'][min(score,3)-1]
        item['severity_reasons'] = reasons
        item['review_required'] = bool(item['review_required'] or item['confidence'] < 0.5 or coverage is None)
    overall = max((i['severity'] for i in items), key=RANK.get, default='faible')
    affected = {i['panel_id'] for i in items if i['panel_id'] is not None}
    reasons = ['highest_grouped_finding'] if items else ['no_damage_detected']
    if len(affected) >= 3 and RANK[overall] < 3:
        overall = 'élevée'; reasons.append('at_least_3_affected_panel_instances')
    return overall, reasons
