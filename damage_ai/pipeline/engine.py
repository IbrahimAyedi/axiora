"""PanelPilot two-model inference adapted from the pinned official pipeline.py."""
import os
import time
from collections import Counter
from pathlib import Path
import cv2
import numpy as np
from ultralytics import YOLO
from .association import associate, group_findings
from .severity import assess

# Canonical adapter retains AXIORA's existing six public damage class names.
ALIASES = {'shattered_glass':'glass_shatter', 'broken_lamp':'lamp_broken', 'flat_tire':'tire_flat'}
PANEL_ALIASES = {'back_window':'rear_window','back_door':'rear_door','back_wheel':'rear_wheel',
                 'back_windshield':'rear_windshield','back_bumper':'rear_bumper','tail_light':'taillight'}

class PanelPilotPipeline:
    def __init__(self, damage_weights, panel_weights):
        self.damage_model = YOLO(str(damage_weights))
        self.panel_model = YOLO(str(panel_weights))
        if self.damage_model.task != 'detect' or self.panel_model.task != 'segment':
            raise ValueError('Expected damage detector and panel segmenter')
        self.names = {k: ALIASES.get(v.replace(' ','_'),v.replace(' ','_')) for k,v in self.damage_model.names.items()}
        if set(self.names.values()) != {'dent','scratch','crack','glass_shatter','lamp_broken','tire_flat'}:
            raise ValueError('Unexpected damage class schema')
        self.panel_names = self.panel_model.names
        self.device = os.getenv('DAMAGE_DEVICE', 'cpu')

    def analyze(self, image_path, output_path, conf=0.25, iou=0.7, imgsz=640):
        started = time.perf_counter()
        image = cv2.imread(str(image_path))
        if image is None: raise ValueError('Invalid image')
        h,w = image.shape[:2]
        damage = self.damage_model.predict(image, conf=conf, iou=iou, imgsz=imgsz, device=self.device, save=False, verbose=False)[0]
        panel_result = self.panel_model.predict(image, conf=float(os.getenv('PANEL_CONF','0.25')), imgsz=640,
                                                retina_masks=True, agnostic_nms=True, device=self.device, save=False, verbose=False)[0]
        panels = []
        if panel_result.masks is not None:
            for poly, cls, confidence in zip(panel_result.masks.xy, panel_result.boxes.cls.int().tolist(), panel_result.boxes.conf.tolist()):
                mask = np.zeros((h,w), np.uint8)
                if len(poly) < 3: continue
                cv2.fillPoly(mask, [poly.astype(np.int32)], 1)
                if not mask.any(): continue
                raw_name = self.panel_names[cls]
                canonical = raw_name.lower().replace('-','_').replace(' ','_')
                panels.append(dict(id='panel-%d'%len(panels), name=PANEL_ALIASES.get(canonical,canonical), model_class_name=raw_name, class_id=cls,
                                   confidence=round(float(confidence),4), mask=mask.astype(bool), area=int(mask.sum())))
        raw = []
        for box, cls, confidence in zip(damage.boxes.xyxy.cpu().tolist(),damage.boxes.cls.int().tolist(),damage.boxes.conf.tolist()):
            box = np.clip(box,0,[w,h,w,h]).astype(int).tolist()
            if box[2] <= box[0] or box[3] <= box[1]: continue
            item = dict(class_id=cls,class_name=self.names[cls],model_class_name=self.damage_model.names[cls],
                        confidence=round(float(confidence),4),confidence_percent=round(float(confidence)*100,2),xyxy=box)
            item.update(associate(box,panels,(h,w)))
            raw.append(item)
        items = group_findings(raw)
        for item in items:
            panel = next((p for p in panels if p['id']==item['panel_id']),None)
            if panel:
                # Union of member box intersections, never union-box empty space or summed duplicate area.
                covered = np.zeros((h,w),bool)
                for x1,y1,x2,y2 in item['member_boxes']: covered[y1:y2,x1:x2] = True
                item['panel_area_ratio'] = round(int((covered & panel['mask']).sum())/panel['area'],4)
            x1,y1,x2,y2 = item.pop('xyxy')
            item.pop('member_boxes')
            item['box'] = dict(x1=x1,y1=y1,x2=x2,y2=y2,width=x2-x1,height=y2-y1)
        severity,reasons = assess(items)
        vis = image.copy(); overlay = image.copy()
        for panel in panels:
            color = [(panel['class_id']*83+60)%220+20,(panel['class_id']*137+40)%220+20,180]
            overlay[panel['mask']] = color
        vis = cv2.addWeighted(vis,0.75,overlay,0.25,0)
        for item in items:
            b = item['box']; color=(0,40,240) if item['severity']=='élevée' else (0,180,255)
            cv2.rectangle(vis,(b['x1'],b['y1']),(b['x2'],b['y2']),color,2)
            label = '%s %.0f%% -> %s' % (item['class_name'],item['confidence']*100,item['panel'])
            cv2.putText(vis,label,(b['x1'],max(16,b['y1']-6)),cv2.FONT_HERSHEY_SIMPLEX,0.45,color,1,cv2.LINE_AA)
        if not cv2.imwrite(str(output_path),vis): raise OSError('Could not save annotation')
        counts = dict(Counter(i['class_name'] for i in items))
        public_panels = [{k:v for k,v in p.items() if k!='mask'} for p in panels]
        return dict(original_image=Path(image_path).name, damage_detected=bool(items), status='damage detected' if items else 'no visible damage detected',
                    detections_count=len(items),raw_detections_count=len(raw),detections=items,damage_items=items,parts=public_panels,
                    severity=severity,severity_reasons=reasons,severity_version=2,
                    classes_count=counts,best_confidence_by_class={n:max(i['confidence'] for i in items if i['class_name']==n) for n in counts},
                    image_shape=dict(height=h,width=w),processing_ms=dict(total=round((time.perf_counter()-started)*1000,2)),
                    pipeline='PanelPilot',review_required=any(i['review_required'] for i in items))
