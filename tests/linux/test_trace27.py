import struct
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
import radio
from test_radio import Port, frame, run


class TraceTests(unittest.TestCase):
    startup = dict(outcome='captured', stopped=True, session='passed', rc=0, windows=[dict(task=4)])

    def test_error_context(self):
        class Failure(Port):
            def read(self,t):
                if not self.events: raise OSError("no receipt")
                return super().read(t)
            def end(self,rc):
                body=bytes.fromhex('040e3a0116fc03')+self.challenge+bytes.fromhex('010500000005c7ff7fa7ac803f01282800670167016701')
                trace=struct.pack('<iI12BHH',-71,1000000,13,2,2,15,3,5,255,25,99,0,0,0,6,5)
                self.events.append(frame(212,body+trace))
        p=Failure('early')
        with self.assertRaisesRegex(RuntimeError,'air trial failed'):
            run(p,self.startup,p)
        log=' '.join(p.logs)
        for item in ('site=pair-input','phase=io','detail=2','error=-71','accept_us=1000000',
                     'rx_op=127 tid=1 ext=25','tx_op=49 tid=1 ext=0','rx_packets=6','lmp_acked=5',
                     'accepted=1 local_setup=1 peer_setup=1','stopped=1'):
            self.assertIn(item,log)
        self.assertNotIn(p.challenge.hex(), log)
        self.assertEqual(len(p.writes),1)

    def exercise(self, primary, late=False, moved=False, busy=False):
        clock=[0.0]
        def delay(t):clock[0]+=t
        def check(*args):
            self.assertEqual(args,('/usr/bin/hcitool','-i','hci0','con'))
            return 'Connections: ACL' if busy or (late and clock[0]<9.0) else 'Connections:'
        def idle(expected):
            if busy and clock[0]>0:raise ValueError("hci0 not idle")
            return 2 if moved and clock[0]>0 else 1
        def claim(*args,**kwargs):
            if primary:raise RuntimeError(primary)
            return True
        with tempfile.TemporaryDirectory(dir='.') as tmp,patch.object(radio.live,'ROOT',Path(tmp)),patch.object(radio.live,'idle',side_effect=idle),patch.object(radio.live,'check',side_effect=check),patch.object(radio.pair,'load',return_value=object()),patch.object(radio.pair,'_claim',side_effect=claim),patch.object(radio,'monotonic',lambda:clock[0]),patch.object(radio,'sleep',side_effect=delay):
            if primary:
                with self.assertRaisesRegex(RuntimeError,primary):radio.execute((2,10),True)
            elif moved or busy:
                with self.assertRaises((ValueError,OSError)):radio.execute((2,10),True)
            else:radio.execute((2,10),True)
            self.assertLessEqual(clock[0],18.5)
            return (Path(tmp)/'trial').read_text()

    def test_primary_retained(self):
        for primary in ('air trial failed','TX STOP UNCONFIRMED'):
            self.assertIn('postflight failed', self.exercise(primary, busy=True))
        self.assertIn('postflight failed',self.exercise('air trial failed',late=True,moved=True))

    def test_passive_recovery(self):
        self.assertIn('postflight hci0 idle',self.exercise('air trial failed',late=True))
        self.assertIn('postflight hci0 idle',self.exercise(None,late=True))
        self.assertIn('postflight failed',self.exercise(None,busy=True))

    def test_success_must_agree_with_controller(self):
        for phase, bits, elapsed, site, error in ((7,31,90,0,0),(8,7,90,0,0),(8,15,0xffffffff,0,0),
                                                  (8,15,90,8,0),(8,15,90,8,-5),(0,0,0,0,0)):
            class Incorrect(Port):
                def end(self,rc):
                    body=bytes.fromhex('040e3a0116fc00')+self.challenge+bytes.fromhex('010500000000c7ff7fa7ac803f01282800670167016701')
                    trace=struct.pack('<iI12BHH',error,elapsed,site,phase,0,bits,3,1,98,0,99,0,0,0,6,5)
                    self.events.append(frame(212,body+trace))
            p=Incorrect('ok')
            with self.subTest(phase=phase,bits=bits,elapsed=elapsed,site=site,error=error),self.assertRaisesRegex(RuntimeError,'air trial failed'):
                run(p,self.startup,p)
            self.assertIn('stopped=1',' '.join(p.logs))

    def test_secure_rejects_plain_controller(self):
        from test_radio_secure import SecurePort
        for phase,bits in ((8,15),(7,15),(8,31),(7,23)):
            class Mismatch(SecurePort):
                def end(self,rc):
                    body=bytes.fromhex('040e3a0116fc00')+self.challenge+bytes.fromhex('010500000000c7ff7fa7ac803f01282800670167016701')
                    trace=struct.pack('<iI12BHH',0,90,0,phase,0,bits,3,1,98,0,99,0,0,0,6,5)
                    self.events.append(frame(212,body+trace))
            p=Mismatch('ok')
            with self.subTest(phase=phase,bits=bits),patch('adapter.secrets.token_bytes',side_effect=lambda n:bytes([91])*n):
                with self.assertRaisesRegex(RuntimeError,'air trial failed'):
                    run(p,self.startup,p,confirm=p.confirm)
                self.assertTrue(p.checked and p.sent)
                self.assertIn('stopped=1',' '.join(p.logs))
                self.assertNotIn('TX STOP UNCONFIRMED',' '.join(p.logs))

    def test_plain_rx_metadata(self):
        for tag, expected in ((0x83,'rx_type=DM1 seqn=0 first_empty=none'),
                              (0xeb,'invalid'), (0xc3,'rx_type=DM1 seqn=0 first_empty=DM1 empty_seqn=0'),
                              (0xfd,'rx_type=DH1 seqn=1 first_empty=DH1 empty_seqn=1'),
                              (0x91,'invalid'), (0x80,'invalid'), (0xa1,'invalid')):
            data=radio.TRACE.pack(-71,0xffffffff,9,1,0,0,tag,1,0,0,76,0,0,0,3,1)
            notes=[]
            with self.subTest(tag=tag):
                if expected=='invalid':
                    with self.assertRaises(ValueError):radio.trace_result(data,notes.append)
                    self.assertFalse(notes)
                else:
                    radio.trace_result(data,notes.append)
                    self.assertIn(expected,notes[2])
        data=radio.TRACE.pack(-71,0xffffffff,9,1,0,0,1,0,0,0,76,0,0,0,2,1)
        notes=[];radio.trace_result(data,notes.append)
        self.assertNotIn('rx_type=',notes[2])
        self.assertIn('llid=1 len=0',notes[2])

    def test_pre_pair_signal(self):
        data=bytearray(radio.TRACE.pack(-71,32241,13,2,2,15,0x86,10,0,0,99,0,0xc2,10,9,6))
        notes=[]
        radio.trace_result(data,notes.append)
        self.assertIn('l2cap_cid=1 code=10 cmd_len=2 signal_acked=1',notes[2])
        for index,value in ((9,7),(11,7),(18,0xff),(19,0)):
            changed=data.copy();changed[index]=value
            with self.subTest(index=index),self.assertRaises(ValueError):
                radio.trace_result(changed,notes.append)

    def test_metadata_allowlist(self):
        for index, value in ((8,25),(9,12),(12,4),(13,28),(14,122),(15,25),(17,42),(18,9),(19,9)):
            sample=bytearray(24)
            sample[index]=value
            notes=[]
            with self.subTest(index=index),self.assertRaises(ValueError):
                radio.trace_result(sample, notes.append)
            self.assertEqual(notes,[])

    def test_first_ack_trace(self):
        for site, words, label in ((25, 0, 'pre'), (25, 2, 'pre'), (25, 255, 'pre'), (26, 4, 'post')):
            data = radio.TRACE.pack(-133, 546969, site, 6, 6, 15, 5, words, 3, 48, 67, 3, 32, 0, 27, 27)
            log = []
            with self.subTest(site=site, words=words):
                self.assertEqual(radio.trace_result(data, log.append, secure=True), (-133, 546969, site, 6, 15))
                line = ' '.join(log)
                for field in (f'site=ccm-{label}-ack', 'cause=config', 'cfg=interrupted', 'probe_late=0x30',
                              'gen_late_changed=1', 'gen_late_clearing=1', 'cfg_status_late=0x20', 'event_status_late=0x00',
                              'words='+('invalid' if words==255 else str(words)), 'lmp_acked=27', 'encrypted=0'):
                    self.assertIn(field, line)
                self.assertNotIn('rx_op=', line)

    def test_session_trace_validation(self):
        base = list((-133, 10, 25, 6, 6, 15, 6, 2, 6, 16, 67, 1, 32, 5, 27, 27))
        changes = ({0:0}, {0:-116}, {0:-5}, {1:11000001}, {2:27}, {2:26}, {3:7}, {4:5}, {5:31}, {5:14},
                   {6:0}, {6:9}, {7:4}, {7:6}, {8:7}, {8:3}, {9:4}, {9:2}, {9:64}, {10:8}, {10:128},
                   {11:4}, {12:64}, {13:8}, {6:1}, {6:4}, {6:5}, {6:5,8:2}, {6:7,9:4},
                   {6:8,9:4,11:0}, {6:8,9:4,10:51}, {2:26,7:255}, {2:26,7:3}, {})
        for change in changes:
            sample = base.copy()
            for index, value in change.items():sample[index] = value
            log = []
            with self.subTest(change=change), self.assertRaises(ValueError):
                radio.trace_result(radio.TRACE.pack(*sample), log.append, secure=bool(change))
            self.assertEqual(log, [])

    def test_session_trace_stop_priority(self):
        from test_radio_secure import SecurePort
        for stopped, stop_code, cause in ((0,359,5), (1,40,5), (0,40,99), (1,359,99), (1,359,5)):
            class Failure(SecurePort):
                def end(self, rc):
                    body = bytes.fromhex('040e3a0116fc03')+self.challenge+bytes([stopped])+bytes.fromhex('0500000005c7ff7fa7ac803f0128')
                    trace = radio.TRACE.pack(-133, 50, 25, 6, 6, 15, cause, 2, 3, 48, 67, 3, 32, 0, 27, 27)
                    self.events.append(frame(212, body+struct.pack('<4H',40,359,stop_code,359)+trace))
            p = Failure('ok')
            unsafe = not stopped or stop_code!=359
            expected = 'TX STOP UNCONFIRMED' if unsafe else 'invalid air trace' if cause==99 else 'air trial failed'
            with self.subTest(stop=stopped,code=stop_code,cause=cause),patch('adapter.secrets.token_bytes',side_effect=lambda n:bytes([91])*n):
                with self.assertRaisesRegex((RuntimeError,ValueError),expected):run(p,self.startup,p,confirm=p.confirm)
            log = ' '.join(p.logs)
            self.assertEqual('TX STOP UNCONFIRMED' in log, bool(unsafe))
            self.assertEqual('arm site=' in log, not unsafe and cause==5)
            self.assertNotIn('cancel buffered=', log)
            self.assertNotIn(p.challenge.hex(),log)
