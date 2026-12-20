"""Transport/state tests use an explicit fake engine; no recordings required."""
import sys, unittest,io,wave,time
from pathlib import Path
from unittest.mock import patch
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from fastapi.testclient import TestClient
import server
from protocol import HEADER
from asr_quality import Recognition

class FakeEngine:
    loaded={}
    def prepare(self,name): self.loaded[name]=True; return name
    def decode(self,name,raw,*args): return 'speech' if any(raw) else ''

class APITests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        server.TOKEN='unit-test-token-not-a-real-secret'
        server.models=FakeEngine()
        cls.client=TestClient(server.app)
        cls.client.__enter__()
        cls.headers={'Authorization':'Bearer '+server.TOKEN}
    @classmethod
    def tearDownClass(cls): cls.client.__exit__(None,None,None)
    def test_load(self):
        with patch("server.subprocess.run") as run:
            self.assertEqual(self.client.get("/v1/load").status_code, 401)
            run.assert_not_called()
            run.return_value.stdout = "10, 1048, 16311\n"
            data = self.client.get("/v1/load", headers=self.headers).json()
            self.assertEqual(data, {"gpu":{"utilization":10,"freeMiB":1048,"totalMiB":16311},"asrWaitMs":0,"asrActiveMs":0})
            run.return_value.stdout = "N/A"
            self.assertIsNone(server.gpu_snapshot())
            run.side_effect = FileNotFoundError()
            self.assertIsNone(self.client.get("/v1/load", headers=self.headers).json()["gpu"])

    def test_no_external_process_control_endpoint(self):
        self.assertEqual(self.client.post('/v1/priority',headers=self.headers,json={}).status_code,404)

    def test_install_identity_is_random_and_persistent(self):
        import os,tempfile,uuid
        with tempfile.TemporaryDirectory() as directory:
            with patch.dict(os.environ,{'LOI_CONFIG_DIR':directory},clear=True):
                first=server.persistent_instance()
                self.assertEqual(str(uuid.UUID(first)),first)
                self.assertEqual(server.persistent_instance(),first)
                self.assertEqual((Path(directory)/'instance-id').stat().st_mode & 0o777,0o600)
            with patch.dict(os.environ,{'LOI_INSTANCE_ID':first},clear=True):
                self.assertEqual(server.persistent_instance(),first)

    def create(self):
        response=self.client.post('/v1/sessions',headers=self.headers,json={'purpose':'meeting','runID':'test-run','model':'turbo','sources':[{'slot':0,'sourceID':'mic'}]})
        self.assertEqual(response.status_code,200)
        return response.json()
    def test_auth_and_format(self):
        self.assertEqual(self.client.get('/v1/models').status_code,401)
        response=self.client.post('/v1/sessions',headers=self.headers,json={'purpose':'meeting','runID':'test','model':'turbo','sources':[{'slot':0,'sourceID':'mic','sampleRate':48000}]})
        self.assertEqual(response.status_code,400)
    def test_duplicate_sequence_and_final_drain(self):
        session=self.create()
        with self.client.websocket_connect(session['streamPath'],headers=self.headers) as ws:
            self.assertEqual(ws.receive_json()['type'],'session.ready')
            pcm=b'\1\0'*1600
            frame=HEADER.pack(b'LOI1',1,0,40,0,0,0,1600,len(pcm),0)+pcm
            ws.send_bytes(frame); ws.send_bytes(frame)
            ws.send_json({'type':'input.end'})
            final=[]
            for _ in range(10):
                event=ws.receive_json()
                if event['type']=='transcript.segment' and event['isFinal']: final.append(event)
                if event['type']=='session.completed': break
            self.assertEqual(len(final),1)
            self.assertEqual(final[0]['endFrame'],1600)
            self.assertEqual(final[0]['text'],'speech')
    def test_malformed_frame_errors(self):
        session=self.create()
        with self.client.websocket_connect(session['streamPath'],headers=self.headers) as ws:
            ws.receive_json(); ws.send_bytes(b'bad')
            self.assertEqual(ws.receive_json()['type'],'error')
    def test_resident_asr_stays_ready_after_cache_age(self):
        body={'role':'asr','model':'turbo'}
        first=self.client.post('/v1/warmup',headers=self.headers,json=body).json()
        for _ in range(30):
            first=self.client.get('/v1/warmup/'+first['jobID'],headers=self.headers).json()
            if first['state']=='ready': break
        self.assertEqual(first['state'],'ready')
        server.jobs[first['jobID']]['readyAt']=0
        second=self.client.post('/v1/warmup',headers=self.headers,json=body).json()
        self.assertEqual(second['state'],'ready')
        self.assertEqual(second['jobID'],first['jobID'])
    def test_cancel_is_idempotent(self):
        session=self.create(); sid=session['sessionID']
        for _ in range(2): self.assertEqual(self.client.delete('/v1/sessions/'+sid,headers=self.headers).status_code,200)
        self.assertNotIn(sid,server.sessions)
    def test_uncertain_metadata_and_context_validation(self):
        old=server.models
        class Uncertain(FakeEngine):
            def decode(self,*args):return Recognition("","uncertain","INVALID_TIMELINE","unverified candidate")
        server.models=Uncertain()
        output=io.BytesIO()
        with wave.open(output,'wb') as wav:
            wav.setnchannels(1);wav.setsampwidth(2);wav.setframerate(16000);wav.writeframes(b'\1\0'*8000)
        wav=output.getvalue()
        body={'model':'large-v3','runID':'quality-test','sourceID':'mic','startFrame':0,'purpose':'meeting'}
        try:
            response=self.client.post('/v1/audio/transcriptions',headers=self.headers,data=body,files={'file':('audio.wav',wav,'audio/wav')})
            self.assertEqual(response.status_code,200)
            item=response.json()['segments'][0]
            self.assertEqual(item['text'],'');self.assertEqual(item['quality'],'uncertain')
            self.assertEqual(item['unverifiedText'],'unverified candidate')
            response=self.client.post('/v1/audio/transcriptions',headers=self.headers,data={**body,'targetOffsetFrames':10000},
                files={'file':('audio.wav',wav,'audio/wav'),'contextFile':('context.wav',wav,'audio/wav')})
            self.assertEqual(response.status_code,400)
        finally:server.models=old
    def test_stream_never_retries_and_keeps_coverage(self):
        old=server.models
        class RepairEngine(FakeEngine):
            def decode(self,name,raw,language,vocabulary,beam,context=b'',previous='',force=False,following=b''):
                assert not force and not context and not following
                if raw.startswith(b'\1\0'):return Recognition('','uncertain','INVALID_TIMELINE','guess')
                return Recognition('second window')
        server.models=RepairEngine()
        try:
            session=self.create()
            with self.client.websocket_connect(session['streamPath'],headers=self.headers) as ws:
                ws.receive_json()
                for seq in range(10):
                    pcm=(b'\1\0' if seq<5 else b'\2\0')*16000
                    ws.send_bytes(HEADER.pack(b'LOI1',1,0,40,0,seq,seq*16000,16000,len(pcm),0)+pcm)
                ws.send_json({'type':'input.end'})
                events=[]
                while True:
                    event=ws.receive_json();events.append(event)
                    if event['type']=='session.completed':break
                first=[x for x in events if x['type']=='transcript.segment' and x['isFinal'] and x['startFrame']==0]
                self.assertEqual(first[0]['quality'],'uncertain');self.assertEqual(first[0]['text'],'')
                self.assertEqual(len(first),1)
                coverage=[x for x in events if x['type']=='coverage.final']
                self.assertEqual([(x['startFrame'],x['endFrame']) for x in coverage],[(0,80000),(80000,160000)])
        finally:server.models=old
    def test_dictation_partial_needs_new_frames_and_final_keeps_beam_three(self):
        old=server.models
        calls=[]
        class CountingEngine(FakeEngine):
            def decode(self,name,raw,language,vocabulary,beam,*args):
                calls.append((len(raw)//2,beam))
                return Recognition('speech')
        server.models=CountingEngine()
        try:
            session=self.client.post('/v1/sessions',headers=self.headers,json={
                'purpose':'dictation','runID':'partial-idle','model':'large-v3',
                'sources':[{'slot':0,'sourceID':'dictation'}]}).json()
            with self.client.websocket_connect(session['streamPath'],headers=self.headers) as ws:
                self.assertEqual(ws.receive_json()['type'],'session.ready')
                pcm=b'\1\0'*16000
                ws.send_bytes(HEADER.pack(b'LOI1',1,0,40,0,0,0,16000,len(pcm),0)+pcm)
                while ws.receive_json()['type']!='transcript.segment':pass
                time.sleep(1.6)
                self.assertEqual(calls,[(16000,1)])
                ws.send_json({'type':'input.end'})
                events=[]
                while True:
                    event=ws.receive_json();events.append(event)
                    if event['type']=='session.completed':break
                self.assertEqual(calls,[(16000,1),(16000,3)])
                coverage=[e for e in events if e['type']=='coverage.final']
                self.assertEqual([(e['startFrame'],e['endFrame']) for e in coverage],[(0,16000)])
        finally:server.models=old
if __name__=='__main__': unittest.main()
