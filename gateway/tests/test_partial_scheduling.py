import asyncio
import threading
import unittest
import time
from unittest.mock import patch
import server
from protocol import HEADER


class PartialSchedulingTests(unittest.IsolatedAsyncioTestCase):
    async def test_stream_end_skips_its_queued_partial_and_drains_final_once(self):
        scheduler=server.Scheduler()
        release,started=threading.Event(),threading.Event()
        def block():
            started.set();release.wait(3)
        class Socket:
            headers={'authorization':'Bearer '+server.TOKEN}
            def __init__(self):self.incoming=asyncio.Queue();self.events=[]
            async def accept(self):pass
            async def receive(self):return await self.incoming.get()
            async def send_json(self,value):self.events.append(value)
            async def close(self):pass
        calls=[]
        class Engine:
            def decode(self,name,raw,language,vocabulary,beam,*args):
                calls.append((len(raw)//2,beam));return 'verified speech'
        async def until(predicate):
            for _ in range(100):
                if predicate():return
                await asyncio.sleep(.01)
            self.fail('Expected stream transition did not occur')
        request=server.SessionRequest(purpose='dictation',runID='queued-stop',model='large-v3',sources=[server.Source(sourceID='dictation',slot=0)])
        ws=Socket();sid='queued-partial-test'
        with patch.multiple(server,scheduler=scheduler,models=Engine(),sessions={sid:(request,time.monotonic())},active_sockets={}):
            await scheduler.start()
            blocker=asyncio.create_task(scheduler.run(10,block));stream=None
            try:
                self.assertTrue(await asyncio.to_thread(started.wait,1))
                stream=asyncio.create_task(server.stream(ws,sid))
                await until(lambda:len(ws.events)>0)
                raw=b'\1\0'*16000
                await ws.incoming.put({'bytes':HEADER.pack(b'LOI1',1,0,40,0,0,0,16000,len(raw),0)+raw,'type':'websocket.receive'})
                await until(lambda:bool(scheduler.partial_keys))
                await ws.incoming.put({'text':'{"type":"input.end"}','type':'websocket.receive'})
                await until(lambda:bool(scheduler.jobs) and not scheduler.partial_keys)
                release.set()
                await asyncio.wait_for(stream,2)
                self.assertEqual(calls,[(16000,3)])
                finals=[e for e in ws.events if e['type']=='coverage.final']
                self.assertEqual([(e['startFrame'],e['endFrame']) for e in finals],[(0,16000)])
                self.assertFalse(any(e['type']=='transcript.segment' and not e['isFinal'] for e in ws.events))
                self.assertEqual(ws.events[-1]['type'],'session.completed')
            finally:
                release.set()
                await blocker
                if stream and not stream.done():stream.cancel()
                if stream:await asyncio.gather(stream,return_exceptions=True)
                scheduler.task.cancel()
                await asyncio.gather(scheduler.task,return_exceptions=True)

    async def test_end_discards_only_matching_queued_partial(self):
        scheduler=server.Scheduler()
        release,started=threading.Event(),threading.Event()
        def block():
            started.set();release.wait(3)
        await scheduler.start()
        tasks=[]
        try:
            tasks.append(asyncio.create_task(scheduler.run(10,block)))
            self.assertTrue(await asyncio.to_thread(started.wait,1))
            order=[]
            partial=asyncio.create_task(scheduler.run(0,order.append,'discarded',partial_key=('one','mic')))
            other=asyncio.create_task(scheduler.run(10,order.append,'other',partial_key=('two','mic')))
            final=asyncio.create_task(scheduler.run(0,order.append,'final'))
            tasks.extend([partial,other,final])
            await asyncio.sleep(0)
            scheduler.discard_partial(('one','mic'))
            self.assertIs(await partial,server.SKIPPED_PARTIAL)
            self.assertFalse(other.done())
            release.set()
            await asyncio.wait_for(asyncio.gather(*tasks),2)
            self.assertEqual(order,['final','other'])
            self.assertEqual(scheduler.partial_keys,{})
        finally:
            release.set()
            await asyncio.gather(*tasks,return_exceptions=True)
            scheduler.task.cancel()
            await asyncio.gather(scheduler.task,return_exceptions=True)

    async def test_active_partial_keeps_gpu_slot_until_decode_returns(self):
        scheduler=server.Scheduler()
        release,started=threading.Event(),threading.Event()
        order=[]
        def decode():
            order.append('partial-start');started.set();release.wait(3)
            order.append('partial-done');return 'partial'
        await scheduler.start()
        tasks=[]
        try:
            partial=asyncio.create_task(scheduler.run(0,decode,partial_key=('one','mic')))
            tasks.append(partial)
            self.assertTrue(await asyncio.to_thread(started.wait,1))
            scheduler.discard_partial(('one','mic'))
            final=asyncio.create_task(scheduler.run(0,order.append,'final'))
            tasks.append(final)
            await asyncio.sleep(.02)
            self.assertFalse(partial.done());self.assertFalse(final.done())
            release.set()
            await asyncio.wait_for(asyncio.gather(*tasks),2)
            self.assertEqual(order,['partial-start','partial-done','final'])
        finally:
            release.set()
            await asyncio.gather(*tasks,return_exceptions=True)
            scheduler.task.cancel()
            await asyncio.gather(scheduler.task,return_exceptions=True)
