"""PanelPilot mask/box overlap matching, conservatively adapted for AXIORA.

No nearest-panel inference: a weak or ambiguous match stays unassigned.
Overlap is a geometric ratio, not a calibrated probability.
"""
import numpy as np

def associate(box, panels, shape, min_overlap=0.20):
    h, w = shape
    x1, y1, x2, y2 = np.clip(box, 0, [w, h, w, h]).astype(int)
    area = max((x2-x1)*(y2-y1), 1)
    candidates = []
    for panel in panels:
        intersection = int(panel['mask'][y1:y2, x1:x2].sum())
        candidates.append((intersection / area, panel['id'], intersection, panel))
    candidates.sort(key=lambda x: (x[0], x[1]), reverse=True)
    best = candidates[0] if candidates else None
    ambiguous = bool(best and len(candidates) > 1 and candidates[1][0] >= min_overlap
                     and best[0] - candidates[1][0] < 0.10)
    if not best or best[0] < min_overlap or ambiguous:
        return dict(panel='unassigned', panel_id=None, panel_overlap=round(best[0], 4) if best else 0.0,
                    panel_confidence=None, panel_area_ratio=None,
                    association_method='ambiguous' if ambiguous else 'insufficient_overlap',
                    also_touches=[c[3]['name'] for c in candidates if c[0] >= min_overlap], review_required=True)
    overlap, _, intersection, panel = best
    return dict(panel=panel['name'], panel_id=panel['id'], panel_overlap=round(overlap, 4),
                panel_confidence=panel['confidence'], panel_area_ratio=round(intersection / panel['area'], 4),
                association_method='mask_overlap',
                also_touches=[c[3]['name'] for c in candidates[1:] if c[0] >= min_overlap],
                review_required=overlap < 0.5)

def box_overlap(a, b):
    intersection = max(0, min(a[2],b[2])-max(a[0],b[0])) * max(0, min(a[3],b[3])-max(a[1],b[1]))
    aa = max(0,a[2]-a[0])*max(0,a[3]-a[1]); ab = max(0,b[2]-b[0])*max(0,b[3]-b[1])
    return intersection/max(aa+ab-intersection,1), intersection/max(min(aa,ab),1)

def group_findings(findings):
    """Connected components by panel instance, class, and IoU/containment.

    Distinct regions remain separate. Confidence is max, never noisy-or inflation.
    """
    remaining = list(range(len(findings))); groups = []
    while remaining:
        component = [remaining.pop(0)]
        cursor = 0
        while cursor < len(component):
            a = findings[component[cursor]]; cursor += 1
            for index in remaining[:]:
                b = findings[index]
                if a['panel_id'] == b['panel_id'] and a['class_name'] == b['class_name']:
                    iou, containment = box_overlap(a['xyxy'], b['xyxy'])
                    if iou >= 0.35 or containment >= 0.75:
                        component.append(index); remaining.remove(index)
        members = [findings[i] for i in component]
        item = dict(max(members, key=lambda f: f['confidence']))
        boxes = [f['xyxy'] for f in members]
        item['xyxy'] = [min(b[0] for b in boxes),min(b[1] for b in boxes),max(b[2] for b in boxes),max(b[3] for b in boxes)]
        item['member_boxes'] = boxes
        item['grouped_detection_count'] = len(members)
        item['id'] = 'damage-%d' % len(groups)
        groups.append(item)
    return groups
