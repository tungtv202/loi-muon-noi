import asyncio, threading, unittest
import server
from unittest.mock import patch

class PriorityTests(unittest.IsolatedAsyncioTestCase):
    async def test_repair_yields_to_text_coalesces_and_never_blocks_dictation(self):
        scheduler=server.Scheduler()
        started,release=threading.Event(),threading.Event()
        class Engine:
            loaded={'large-v3':True}
            calls=0
            def decode(self,*args):
                self.calls+=1
                started.set()
                release.wait(3)
                return 'repair'
        engine=Engine()
        lock=asyncio.Lock()
        with patch.multiple(server,scheduler=scheduler,models=engine,text_lock=lock,repair_lock=asyncio.Lock()):
            await scheduler.start()
            try:
                async with lock:
                    pending=[asyncio.create_task(server.repair('same',('large-v3',))) for _ in range(2)]
                    await asyncio.sleep(.08)
                    self.assertFalse(started.is_set())
                self.assertTrue(await asyncio.to_thread(started.wait,1))
                order=[]
                meeting=asyncio.create_task(scheduler.run(10,order.append,'meeting'))
                voice=asyncio.create_task(scheduler.run(0,order.append,'voice'))
                await asyncio.wait_for(asyncio.gather(meeting,voice),1)
                self.assertEqual(order,['voice','meeting'])
                self.assertFalse(pending[0].done())
                release.set()
                await asyncio.gather(*pending)
                self.assertEqual(engine.calls,1)
            finally:
                release.set()
                scheduler.task.cancel()
