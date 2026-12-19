import re
import struct

def window(mask):
    spans = re.finditer('1+', format(mask, '016b')[::-1])
    return max(((s.end()-s.start(), s.start()) for s in spans), key=lambda v:v[0], default=(0,0))

def calibration(page):
    data, clock, valid, path, tap, reserved = struct.unpack('<HHBBBB', page)
    choices = [window(data), window(clock)]
    selected = int(choices[1][0] > choices[0][0])
    width, lo = choices[selected]
    if not width or (valid,path,tap,reserved)!=(1,selected,lo+width//2,0):
        raise ValueError('RX calibration selection')
    return dict(path=('data','clock')[path],tap=tap,width=width,lo=lo,hi=lo+width-1,
                scanned_0x006=255-tap if path else tap,target_0x006=tap<<(4*path))
