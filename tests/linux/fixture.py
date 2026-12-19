import ctypes as c
from pair import transact, load, adapter
class Fake:
    def __init__(self,mode):
        self.mode=mode
        self.calls=[]
        self.rx=b''
        self.writes=0
    def libusb_init(self,p):return 0
    def libusb_exit(self,p):self.calls.append('exit')
    def libusb_open_device_with_vid_pid(self,p,v,d):
        assert (v,d)==(0x1a86,0x5537)
        return self.mode!='open'
    def libusb_get_device(self,h):return 1
    def libusb_get_bus_number(self,d):return 2
    def libusb_get_device_address(self,d):return 10 if self.mode!='changed' else 11
    def libusb_claim_interface(self,h,i):
        assert i==0
        return -6 if self.mode=='busy' else 0
    def libusb_release_interface(self,h,i):
        self.calls.append('release')
        return -4 if self.mode=='release' else 0
    def libusb_close(self,h):self.calls.append('close')
nonce=b'~}\x00\n\xff\x80A'
class Pair(Fake):
    def __init__(self,mode):
        super().__init__(mode)
        self.lib=c.CDLL("../peer25.so")
        self.lib.output.restype=c.c_void_p
        self.lib.start({'late':1,'lost':2,'startup':3,'invalid':4,'session':5,'unstopped':6,'unsafe':7,'post':8,'cleanup':9,'both':10,'partial':11,'same':12}.get(mode,0))

        self.wire=[]
        self.stage=0
    def libusb_bulk_transfer(self,h,ep,buf,size,n,ms):
        assert 0<ms<=500
        if ep==2:
            packet=bytes(buf[:size])
            if not self.wire or packet!=self.wire[-1]:self.stage+=1
            seq=self.stage
            assert packet==adapter.frame(seq,adapter.COMMAND if seq==1 else bytes.fromhex('0114fc08')+nonce+bytes([seq-2]))
            self.wire.append(packet)
            n._obj.value=size
            for v in packet:
                k=self.lib.feed_byte(v)
                if k>0:self.rx=c.string_at(self.lib.output(),k)
            assert self.rx
            if seq==2 and self.mode=='usb20':
                self.rx=adapter.frame(seq,bytes.fromhex('040e140114fc00')+nonce+bytes([0])+b'USB20'+bytes([41,3,1]))
            if seq==211:
                if self.mode=='lastretry' and len(self.wire)<213:self.rx=b''
                if self.mode=='timeout':self.rx=b''
                if self.mode=='truncated':self.rx=self.rx[:-1]
                if self.mode=='cancel':raise InterruptedError('cancelled')
            if seq==3:
                if self.mode=='retry' and len(self.wire)==3:self.rx=b''
                if self.mode=='crc':self.rx=self.rx[:-2]+bytes([self.rx[-2]^1])+b'~'
                if self.mode=='old':self.rx=adapter.frame(seq,adapter.EVENT,0x4f424319)
            return 0
        assert ep==130
        if not self.rx:return -7
        chunk,self.rx=self.rx[:3],self.rx[3:]
        c.memmove(buf,chunk,len(chunk));n._obj.value=len(chunk)
        return 0
