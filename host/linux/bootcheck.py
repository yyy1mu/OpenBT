import struct


def decode_checks(pages):
    return {name:dict(zip(('state','window'),struct.unpack('<II',page)))
            for name,page in zip(('reset','clock','shutdown'),pages,strict=True)}


def validate_checks(checks):
    for name in ('reset','clock','shutdown'):
        state,window=checks[name]['state'],checks[name]['window']
        if type(state)!=int or type(window)!=int or window&~14 or state not in (0xe0000000,0xe0000001) or (name=='clock' and state!=0xe0000001):
            raise ValueError('invalid successful boot '+name)
