import unittest
from unittest.mock import patch
import radio


class TraceTests(unittest.TestCase):
    def trace(self,detail=129,secure=True,op=254,ext=33,pending=34):
        lines=[]
        frame=radio.TRACE.pack(-71,3964414,17,7,detail,31,3,2,op,ext,254,34,128+64,pending,23,15)
        radio.trace_result(frame,lines.append,secure=secure)
        return ' '.join(lines)

    def test_reason(self):
        line=self.trace()
        for text in ('USB35S','fault=ack-interrupted','rx_op=127 tid=0 ext=33','tx_op=127 tid=0 ext=34','rx_next=1','pending=34','accept_us=3964414'):
            self.assertIn(text,line)

    def test_set_afh_trace(self):
        for code,mode in [(1,'unseen'),(2,'disabled'),(3,'enabled')]:
            line=self.trace(pending=(code<<6)|34)
            for text in ('USB35T','set_afh='+mode,'pending=34','fault=ack-interrupted'):
                self.assertIn(text,line)
            with self.assertRaises(ValueError):self.trace(pending=(code<<6)|45)

    def test_invalid(self):
        for kwargs in [dict(secure=False),dict(detail=255),dict(op=2),dict(pending=45)]:
            with self.assertRaises(ValueError):self.trace(**kwargs)

    def test_require_late_round_trip(self):
        import hold35
        proof = (b'1000ms keyboard target=peer ID_INPUT_KEYBOARD=1\n'
                 b'5100ms probe serial=15 psm=4097\n5130ms probe matched serial=15\n'
                 b'6000ms HID verified input_pairs=0\n6020ms USB35T fault=none set_afh=disabled last_control_len=16\n')
        hold35.verify_hold(proof)
        for k,v in [(b'5100',b'3000'),(b'matched serial=15',b'matched serial=14'),
                    (b'USB35T',b'USB35S'),(b'pairs=0',b'pairs=1')]:
            with self.assertRaises(ValueError):hold35.verify_hold(proof.replace(k,v))

    @patch('socket.gethostname', return_value='omnicore-lab')
    @patch('os.geteuid', return_value=1000)
    def test_no_key_hold(self, _uid, _hostname):
        import hold35
        with patch('live.idle',return_value=('2-2',None,1752772)),patch('one35.preflight',return_value=((1,11),('1-1','node',123))),patch('builtins.print'),patch('pathlib.Path.read_bytes',return_value=b''),patch('hold35.verify_hold'),patch('discover34.execute') as run,patch('keyboard35.Host') as host,patch('sys.argv',['hold35.py']),patch('signal.signal'),patch('signal.alarm'),patch('os.umask'),patch('resource.setrlimit'):
            hold35.main()
            self.assertEqual(run.call_args.args,((1,11),False))
            self.assertEqual(run.call_args.kwargs['required_identity'],('1-1','node',123))
            run.call_args.kwargs['factory']()
            self.assertGreaterEqual(host.call_args.kwargs['hold'],5)
            self.assertFalse(host.call_args.kwargs.get('manual',False))
