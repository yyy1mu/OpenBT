from time import monotonic, sleep
import dbus
from bluez_agent import AGENT, DEVICE, PATH, CompareAgent, DBusGMainLoop

loop = DBusGMainLoop()
server = dbus.SessionBus(private=True, mainloop=loop)
client = dbus.SessionBus(private=True, mainloop=loop)
try:
    agent = CompareAgent(server, client.get_unique_name())
    proxy = dbus.Interface(client.get_object(server.get_unique_name(),PATH,introspect=False), AGENT)
    end = monotonic()+2
    agent.arm(end)
    replies = []
    proxy.RequestConfirmation(dbus.ObjectPath(DEVICE),dbus.UInt32(0),reply_handler=lambda:replies.append(True),
                              error_handler=lambda error:replies.append(False),timeout=2)
    assert agent(0,end)
    while not replies and monotonic()<end:
        agent.pump()
        sleep(0.001)
    assert replies == [True] and agent.pending is None
    print('PRIVATE_DBUS_ASYNC_CONFIRM_PASS')
finally:
    client.close()
    server.close()
