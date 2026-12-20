import sys,unittest
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from protocol import HEADER,unpack_frame,segment_id

class ProtocolTests(unittest.TestCase):
    def test_frame_and_retry_identity(self):
        pcm=b'\0\0'*1600
        packet=HEADER.pack(b'LOI1',1,0,40,1,3,16000,1600,len(pcm),0)+pcm
        self.assertEqual(unpack_frame(packet),(1,3,16000,pcm))
        self.assertEqual(segment_id('run','mic',16000),segment_id('run','mic',16000))
        self.assertNotEqual(segment_id('run','mic',16000),segment_id('newrun','mic',16000))
    def test_malformed_and_oversized(self):
        for raw in [b'',b'LOI1',HEADER.pack(b'LOI1',1,0,40,0,0,0,16001,32002,0)+b'\0'*32002,HEADER.pack(b'LOI1',1,0,40,0,0,0,1,2,0)]:
            with self.assertRaises(ValueError):unpack_frame(raw)
if __name__=='__main__': unittest.main()
