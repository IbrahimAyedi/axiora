import numpy as np
import pytest
from pipeline.association import associate,group_findings
from pipeline.severity import assess
from estimator.panel_cost import estimate_panel_cost

def panel(name='front_bumper',ident='panel-0',x=0):
    mask=np.zeros((100,200),bool);mask[10:90,x:x+80]=True
    return dict(id=ident,name=name,mask=mask,area=int(mask.sum()),confidence=0.9)

def finding(kind='crack',box=None,panel_id='panel-0',coverage=0.1):
    return dict(id='damage-0',class_name=kind,xyxy=box or [0,10,40,40],confidence=0.9,panel='front_bumper',panel_id=panel_id,
                panel_area_ratio=coverage,review_required=False)

def test_overlap_and_unassigned():
    assert associate([0,10,40,40],[panel()],(100,200))['panel']=='front_bumper'
    assert associate([150,10,190,40],[panel()],(100,200))['panel']=='unassigned'
    assert associate([0,10,40,40],[],(100,200))['panel']=='unassigned'

def test_ambiguous_does_not_invent_panel():
    assert associate([0,10,40,40],[panel(),panel('hood','panel-1')],(100,200))['association_method']=='ambiguous'

def test_group_duplicates_keep_distinct_regions_and_instances():
    items=[finding(box=[0,10,40,40]),finding(box=[2,12,38,38]),finding(box=[1,11,39,39]),
           finding(box=[60,60,80,80]),finding(box=[0,10,40,40],panel_id='panel-1')]
    groups=group_findings(items)
    assert len(groups)==3
    assert groups[0]['grouped_detection_count']==3
    assert groups[0]['confidence']==0.9

@pytest.mark.parametrize('kind',['glass_shatter','lamp_broken','tire_flat'])
def test_destructive_is_high_even_without_panel(kind):
    items=[finding(kind=kind,panel_id=None,coverage=None)]
    assert assess(items)[0]=='élevée'
    assert items[0]['review_required']

def test_panel_coverage_and_multi_panel():
    assert assess([finding(coverage=0.4)])[0]=='élevée'
    assert assess([finding(coverage=0.01)])[0]=='moyenne'
    assert assess([finding('scratch',panel_id='panel-%s'%i) for i in range(3)])[0]=='élevée'

def test_cost_once_per_panel_even_distinct_regions():
    items=[finding(),finding(box=[60,60,80,80])];assess(items)
    result=estimate_panel_cost({'make':'Any','model':'Any'},items)
    assert len(result['estimations'])==1
    assert result['min']==200
    assert result['max']==650
    assert result['indicative']
    assert items[0]['cost_scope_id']==items[1]['cost_scope_id']

def test_headlight_exact_vehicle_prices_and_no_tail_lamp_guess():
    items=[finding('lamp_broken')];items[0]['panel']='headlight';assess(items)
    result=estimate_panel_cost({'make':'Peugeot','model':'208'},items)
    assert result['min']==310 and result['max']==920
    items[0]['panel']='taillight'
    result=estimate_panel_cost({'make':'Peugeot','model':'208'},items)
    assert not result['complete']
    assert result['min']==60

def test_zero_damage_has_zero_cost():
    assert estimate_panel_cost({},[])['recommended_total']==0
