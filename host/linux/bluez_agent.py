from contextlib import contextmanager
from time import monotonic, sleep
import dbus
import dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib
from air import SOURCE, TARGET

AGENT = 'org.bluez.Agent1'
PATH = '/org/omnicore/USB24'
ADAPTER = '/org/bluez/hci0'
DEVICE = ADAPTER + '/dev_' + TARGET.replace(':', '_')


class Rejected(dbus.DBusException):
    _dbus_error_name = 'org.bluez.Error.Rejected'


class CompareAgent(dbus.service.Object):
    def __init__(self, bus, owner):
        super().__init__(bus, PATH if bus is not None else None)
        self.owner = owner
        self.pending = None
        self.deadline = None
        self.closed = False
        self.context = GLib.MainContext.default()

    def arm(self, deadline):
        if self.deadline is not None or self.closed or deadline <= monotonic():
            raise RuntimeError('invalid comparison window')
        self.deadline = deadline

    def reject(self):
        self.closed = True
        pending, self.pending = self.pending, None
        if pending:
            pending[2](Rejected('comparison rejected'))

    @dbus.service.method(AGENT, in_signature='ou', out_signature='',
                         async_callbacks=('accept', 'deny'), sender_keyword='sender')
    def RequestConfirmation(self, device, passkey, accept, deny, sender=None):
        if (sender != self.owner or device != DEVICE or self.closed or
                self.deadline is None or not 0 <= passkey <= 999999):
            deny(Rejected('unexpected confirmation'))
            return
        if self.pending or monotonic() >= self.deadline:
            self.reject()
            deny(Rejected('stale confirmation'))
            return
        self.pending = int(passkey), accept, deny

    @dbus.service.method(AGENT, in_signature='', out_signature='', sender_keyword='sender')
    def Cancel(self, sender=None):
        if sender != self.owner:
            raise Rejected('wrong sender')
        self.closed = True
        self.pending = None

    @dbus.service.method(AGENT, in_signature='', out_signature='', sender_keyword='sender')
    def Release(self, sender=None):
        self.Cancel(sender)

    def pump(self):
        for _ in range(16):
            if not self.context.iteration(False):
                break

    def __call__(self, number, deadline):
        if self.closed or self.deadline is None:
            raise RuntimeError('comparison unavailable')
        limit = min(deadline, self.deadline)
        while monotonic() < limit:
            self.pump()
            if self.closed:
                raise RuntimeError('comparison cancelled')
            if monotonic() >= limit:
                break
            if self.pending:
                if number != self.pending[0]:
                    self.reject()
                    return False
                accept = self.pending[1]
                self.pending = None
                self.closed = True
                accept()
                return True
            sleep(0.002)
        self.reject()
        raise TimeoutError('BlueZ comparison deadline')


@contextmanager
def registered():
    bus = dbus.SystemBus(private=True, mainloop=DBusGMainLoop())
    try:
        owner = bus.get_name_owner('org.bluez')
        objects = dbus.Interface(bus.get_object(owner,'/'), 'org.freedesktop.DBus.ObjectManager')
        devices = objects.GetManagedObjects(timeout=2)
        adapter = devices[ADAPTER]['org.bluez.Adapter1']
        device = devices.get(DEVICE, {}).get('org.bluez.Device1', {})
        if adapter['Address'] != SOURCE or not adapter['Powered']:
            raise RuntimeError('wrong Bluetooth controller')
        if any(device.get(k) for k in ('Connected','Paired','Bonded')):
            raise RuntimeError('fresh pairing requires an idle unpaired target')
        manager = dbus.Interface(bus.get_object(owner,'/org/bluez'), 'org.bluez.AgentManager1')
        agent = CompareAgent(bus, owner)
        try:
            manager.RegisterAgent(PATH, 'DisplayYesNo', timeout=2)
            try:
                yield agent
            finally:
                try:
                    agent.reject()
                finally:
                    manager.UnregisterAgent(PATH, timeout=2)
        finally:
            agent.remove_from_connection()
    finally:
        bus.close()
