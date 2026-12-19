from pathlib import Path
from unittest.mock import patch
from tempfile import TemporaryDirectory
import subprocess,os,fcntl,shutil
import live
from fixture import Pair,nonce

def case(mode):
    with TemporaryDirectory(dir='.') as tmp:
        root=Path(tmp);sys=root/'sys';node=root/'usb/002/010';node.parent.mkdir(parents=True);node.touch()
        d=sys/'2-1';i=d/'2-1:1.0';i.mkdir(parents=True)
        for k,v in dict(idVendor='1a86',idProduct='5537',product='OmniCore SDR',busnum='2',devnum='10',dev='189:137',bConfigurationValue='1').items():
            (d/k).write_text(v+'\n')
        (i/'bInterfaceClass').write_text('ff\n')
        for ep in ('02','82'):
            e=i/('ep_'+ep);e.mkdir();(e/'bmAttributes').write_text('02');(e/'bEndpointAddress').write_text(ep)
        if mode=='duplicate':shutil.copytree(d,sys/'2-2')
        if mode=='wrong':(d/'product').write_text('Other')
        if mode=='moved':(d/'devnum').write_text('11')
        if mode=='missing':(i/'ep_82/bmAttributes').unlink()
        if mode=='interrupt':(i/'ep_02/bmAttributes').write_text('03')
        if mode=='bound':(i/'driver').symlink_to('kernel')
        if mode=='used':(root/'trial').touch()
        if mode=='dev':(d/'dev').write_text('189:999')
        def run(args,**kw):
            cmd=Path(args[0]).name
            if cmd=='hciconfig':return subprocess.CompletedProcess(args,0,'hci0: Type: Primary\n BD Address: 02:00:00:00:00:11\n UP RUNNING\n' if mode!='hci' else 'DOWN','')
            if cmd=='hcitool':return subprocess.CompletedProcess(args,0,'Connections:\n'+('ACL' if mode=='acl' else ''),'')
            assert cmd=='fuser'
            return subprocess.CompletedProcess(args,0 if mode=='busy' else 1,'','error' if mode=='error' else '')
        u=Pair(mode if mode!="busy" else "normal")
        if mode=='lock':
            fd=os.open(root,os.O_DIRECTORY|os.O_RDONLY)
            fcntl.flock(fd,fcntl.LOCK_EX|fcntl.LOCK_NB)
        if mode in ('edited','unverified','missinglog'):
            close=u.libusb_close
            def edit(h):
                close(h)
                path=root/'trial'
                log=path.read_text()
                if mode=='edited':log=log.replace('page 8 ','page 7 ')
                elif mode=='unverified':log=log.replace('confirmed 4','confirmed 5')
                else:log=log.partition('submit 3')[0]
                path.write_text(log)
            u.libusb_close=edit
        if mode=='after':
            close=u.libusb_close
            def disconnect(h):
                close(h)
                (d/'devnum').write_text('11')
            u.libusb_close=disconnect
        with patch('secrets.token_bytes',return_value=nonce),patch.object(live,'SYS',sys),patch.object(live,'USB',root/'usb'),patch.object(live,'ROOT',root),patch.object(live,'device_id',return_value='189:137'),patch.object(live.subprocess,'run',side_effect=run),patch.object(live.pair,'load',return_value=u):
            try:result=live.execute((2,10))
            except (ValueError,OSError):
                assert mode not in success,mode
                assert len(u.wire)==(213 if mode=="timeout" else 2 if mode=="usb20" else 211 if mode in ('after','edited','unverified','missinglog','invalid','release','truncated','cancel') else 3 if mode in ('crc','old') else 0),mode
            else:
                assert result['outcome']==success[mode] and len(u.wire)==211+(mode=='retry')+2*(mode=='lastretry'),mode
                if mode=="both":assert result["session"]=="failed" and result["rf"]=="lost"
                if mode=="post":assert result["session"]=="passed" and result["post"]==16
                if mode in ("unsafe","startup","cleanup"):assert result["session"]=="skipped"
                assert nonce.hex() not in (root/'trial').read_text()
            if u.wire:assert u.calls==['release','close','exit']
            if mode=='changed':assert u.calls==['close','exit']
            if mode=='invalid':assert 'page 209 ' in (root/'trial').read_text()
        if mode=='lock':os.close(fd)
success=dict(lastretry='captured',partial='cancelled',same='coverage_insufficient',normal='captured',retry='captured',late='late',lost='lost',startup='safety_failed',session='session_failed',unstopped='stop_unconfirmed',unsafe='safety_failed',post='safety_failed',cleanup='cleanup_failed',both='lost')
modes=list(success)+' duplicate wrong moved missing interrupt bound used dev hci acl busy error lock after crc old edited unverified missinglog invalid release changed usb20 timeout truncated cancel'.split()
import sys
if len(sys.argv)==2:
    case(sys.argv[1])
    sys.exit(0)
for mode in modes:subprocess.run([sys.executable,"-EB",__file__,mode],check=True)
print('USB28_MOCK_LIVE_PASS',len(modes))
