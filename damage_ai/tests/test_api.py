import io
import os
import json
from pathlib import Path
from unittest.mock import patch
import pytest
from PIL import Image
import app as api
import security

@pytest.fixture
def client(tmp_path,monkeypatch):
    monkeypatch.setenv('AXIORA_AUTH_TEST_MODE','1')
    monkeypatch.setattr(api,'UPLOAD_DIR',tmp_path/'uploads')
    monkeypatch.setattr(api,'RESULTS_DIR',tmp_path/'results')
    app=api.create_app();app.config.update(TESTING=True,YOLO_RATE_LIMIT_PER_MIN=10000)
    with app.app_context():
        security.install_test_verifier(lambda token: dict(uid=token,email_verified=token!='unverified'))
    api._admission=None
    yield app.test_client()
    security.clear_test_verifier();security.limiter.reset()

def image():
    stream = io.BytesIO()
    sample = Image.new('RGB', (24, 24))
    sample.paste('white', (6, 6, 18, 18))
    sample.save(stream, 'PNG')
    stream.seek(0)
    return stream

class FakePipeline:
    names={0:'crack'};panel_names={0:'front_bumper'}
    def analyze(self,path,output,**kwargs):
        Image.new('RGB',(24,24)).save(output,'JPEG')
        return dict(detections_count=0,damage_detected=False,detections=[],damage_items=[],parts=[],severity='faible',
                    classes_count={},best_confidence_by_class={},original_image=path.name)

AUTH={'Authorization':'Bearer user-1'}

def test_auth_required(client):
    assert client.post('/api/predict').status_code==401
    assert client.get('/api/classes').status_code==401
    assert client.get('/api/health/details').status_code==401

def test_unverified_rejected(client):
    assert client.post('/api/predict',headers={'Authorization':'Bearer unverified'}).status_code==403

def test_missing_image(client):
    response=client.post('/api/predict',headers=AUTH)
    assert response.status_code==400 and response.json['code']=='MISSING_IMAGE'

def test_remote_url_rejected(client):
    assert client.post('/api/predict',headers=AUTH,json={'image_url':'http://127.0.0.1/'}).status_code==400

@pytest.mark.parametrize('field,value',[('conf','nan'),('conf','inf'),('conf','0'),('iou','2'),('imgsz','2'),('imgsz','abc')])
def test_invalid_parameters(client,field,value):
    assert client.post('/api/predict',headers=AUTH,data={field:value}).status_code==400

def test_bad_image_and_extension(client):
    assert client.post('/api/predict',headers=AUTH,data={'images':(io.BytesIO(b'bad'),'x.jpg')}).status_code==422
    assert client.post('/api/predict',headers=AUTH,data={'images':(image(),'x.exe')}).status_code==415
    assert list(api.UPLOAD_DIR.rglob('*'))==[]


def test_blank_image_is_rejected_before_inference(client, monkeypatch):
    monkeypatch.setattr(api, 'get_model', lambda: pytest.fail('Blank image reached the model'))
    stream = io.BytesIO()
    Image.new('RGB', (64, 48), 'white').save(stream, 'JPEG')
    stream.seek(0)
    response = client.post('/api/predict', headers=AUTH, data={'images': (stream, 'blank.jpg')})
    assert response.status_code == 422
    assert response.json['code'] == 'NO_IMAGE_DETAIL'
    assert list(api.UPLOAD_DIR.rglob('*')) == []

def test_json_and_authenticated_artifact_ownership(client,monkeypatch):
    monkeypatch.setattr(api,'loaded_model',FakePipeline())
    response=client.post('/api/predict',headers=AUTH,data={'images':(image(),'x.png')})
    assert response.status_code==200,response.json
    body=response.json;result=body['results'][0]
    assert body['pipeline']=='PanelPilot' and body['success']
    assert result['annotated_image_url'].startswith('/api/results/')
    assert result['cost_estimation']['indicative']
    assert client.get(result['annotated_image_url']).status_code==401
    assert client.get(result['annotated_image_url'],headers={'Authorization':'Bearer another-user'}).status_code==404
    good=client.get(result['annotated_image_url'],headers=AUTH)
    assert good.status_code==200 and good.mimetype=='image/jpeg'
    Image.open(io.BytesIO(good.data)).verify()
    meta=api.result_meta_path(body['request_id'])
    data=json.loads(meta.read_text());data['expiry']=0;meta.write_text(json.dumps(data))
    assert client.get(result['annotated_image_url'],headers=AUTH).status_code==404
    assert list(api.UPLOAD_DIR.rglob('*'))==[]

def test_failure_cleanup_and_no_internal_error_disclosure(client,monkeypatch):
    class Broken(FakePipeline):
        def analyze(self,*args,**kwargs): raise RuntimeError('private-path-secret')
    monkeypatch.setattr(api,'loaded_model',Broken())
    response=client.post('/api/predict',headers=AUTH,data={'images':(image(),'x.png')})
    assert response.status_code==500 and 'private-path-secret' not in response.text
    assert list(api.UPLOAD_DIR.rglob('*'))==[]
    assert list(api.RESULTS_DIR.rglob('*'))==[]

def test_classes_health_and_no_cors_wildcard(client,monkeypatch):
    monkeypatch.setattr(api,'loaded_model',FakePipeline())
    assert client.get('/api/classes',headers=AUTH).json['panel_classes']=={'0':'front_bumper'}
    assert client.get('/health').json=={'ok':True,'service':'damage'}
    assert client.get('/health',headers={'Origin':'https://untrusted.invalid'}).headers.get('Access-Control-Allow-Origin')!='*'

def test_test_verifier_cannot_install_in_production(monkeypatch):
    monkeypatch.delenv('AXIORA_AUTH_TEST_MODE',raising=False)
    with pytest.raises(RuntimeError): security.install_test_verifier(lambda t:{'uid':'x'})
