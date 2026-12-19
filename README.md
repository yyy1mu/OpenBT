# OpenBT

[简体中文](README.zh-CN.md) · [Baseband RTL](fpga/rtl.f) · [Offline tests](tests/run.sh) · [Third-party notices](THIRD_PARTY.md)

OpenBT starts with a **Bluetooth Classic Basic Rate (BR) baseband**. The goal is to make it possible to study and change how a Bluetooth endpoint works, from the radio samples and 625 µs slots up to an encrypted connection with a real peer. We plan to extend the implementation to more Bluetooth features and hardware platforms.

The first hardware target is **OmniCore SDR** (Zynq-7020 and AD9361). In the current experimental build, OpenBT runs as a **Peripheral**. A separate Bluetooth controller acts as the Central. The Linux host controls the board over USB; it does not schedule individual radio slots.

[![OpenBT USB35P architecture: receive and transmit paths between the AD9361, Zynq FPGA, ARM Cortex-A9 and Linux host](docs/images/OpenBT-architecture.png)](docs/images/OpenBT-architecture.svg)

## What works today

On the **USB35P** snapshot, a Linux peer reconnected using an existing bond, exchanged encrypted L2CAP data and recognized OpenBT as a HID keyboard. This is a baseband and interoperability experiment, not a general-purpose USB Bluetooth adapter or a qualified keyboard.

| Test on hardware | Result |
| --- | --- |
| Secure Connections reconnect | Linux reported `BT_SECURITY=4` and a 16-byte key. |
| L2CAP | An 80-byte payload was fragmented and reassembled in both directions. |
| SDP and HID | The peer queried the service, opened Control and Interrupt channels, and reported `ID_INPUT_KEYBOARD=1`. No keystrokes were sent. |
| Sustained traffic | 13 additional echoes succeeded. The 14th did not return. Progress stopped at about 4.19 seconds; the cause is unresolved. |
| Fresh pairing with macOS | L2CAP signaling was observed, but SDP failed and pairing did not complete. |

These results come from the original board tests. Offline tests do not reproduce the radio link. Other boards and Bluetooth modes are not claimed as supported.

## How the controller is split

```text
Linux host                 USB adapter, BlueZ integration, L2CAP, SDP, HID
    │ USB / CH32H417
Zynq ARM Cortex-A9         radio setup, link management, pairing, session setup
    │ AXI
Zynq FPGA                  slot timing, hopping, ARQ, AES-CCM, packet processing
    │ LVDS
AD9361                     2.4 GHz radio  <——>  Bluetooth Classic peer
```

To follow a connection through the source:

1. Start with [slot scheduling](fpga/board-checked/ip_repo/user/BR_RADIO_AXI_1.0/hdl/br_connection_slots.v), [channel selection](fpga/board-checked/ip_repo/user/BR_RADIO_AXI_1.0/hdl/br_connection_channel.v) and [radio control](fpga/board-checked/ip_repo/user/BR_RADIO_AXI_1.0/hdl/br_connection_radio.v). The [RTL list](fpga/rtl.f) also covers logic packaged inside the board-control IP.
2. Follow the [ARM entry point](firmware/app/main.c) into [link management](firmware/app/obc_air_lmp.c) and the [Secure Connections code](firmware/sc02/). The FPGA handles [AES-CCM](fpga/board-checked/ip_repo/user/CH32H417_IP/ip_repo/BOARD_CTRL_AXI_1.0/hdl/obc_ccm.v) on the packet path.
3. Inspect the [Linux adapter](host/linux/adapter.py), [L2CAP](host/linux/l2cap34.py), [SDP](host/linux/sdp34.py) and [HID](host/linux/hid35.py) code. The [macOS helper](host/macos/) runs on the peer side; [mac35.py](host/linux/mac35.py) runs on Linux.

## Run without a board

From the repository root on Linux, use Bash, GNU coreutils, GCC with ASan/UBSan, and system Python 3.10+ with D-Bus, PyGObject and the Secret 1 typelib. On Debian-based systems the usual packages are `build-essential python3 python3-dbus python3-gi gir1.2-secret-1`.

```bash
sha256sum -c SHA256SUMS --quiet
bash tests/run.sh
```

Run the checksum command on an unmodified snapshot. The test runner builds the native fixtures in a temporary directory. Three tests that depend on private historical board captures are skipped. The macOS wire-format check only needs Xcode Command Line Tools:

```bash
mkdir -p build
clang -fobjc-arc -framework Foundation -framework IOBluetooth \
  host/macos/mac_usb35m.m -o build/mac_usb35m
build/mac_usb35m --self-test
```

## Build for OmniCore

USB35P uses the FPGA baseline frozen at USB32. With Vivado 2018.3 on Linux, check the design inputs before synthesis:

```bash
cd fpga
sha256sum -c adi.sha256 --quiet
xvlog -f rtl.f
cd board-checked
vivado -mode batch -source ../synth.tcl -tclargs preflight
```

`OBC_SYNTH_PREFLIGHT_PASS 189` confirms the expected input set, not routing or timing closure. The ARM build requires Xilinx SDK 2018.3, a matching board support package (BSP) and a local Docker image. See the [Chinese build guide and artifact hashes](README.zh-CN.md#构建与版本核对) and [link script](firmware/link.sh). No toolchain, BSP, first-stage bootloader, bridge firmware, bitstream or flashable image is bundled.

Live tools use placeholder peer addresses and host checks. Some require earlier hardware records that are not distributed. Use only authorized devices in a controlled RF environment, retain manual pairing confirmation and keep local bindings and logs private.

## Next steps

- Diagnose the stalled encrypted connection and verify longer sessions.
- Complete fresh pairing and service discovery with macOS.
- Extend Bluetooth functionality and bring the baseband to additional hardware platforms.

## Licensing

OpenBT aims to be an open-source Bluetooth implementation. This snapshot has **no single repository-wide license**. The OmniCore board project, ADI components and other dependencies have different terms. See [third-party notices and redistribution checks](THIRD_PARTY.md) before redistributing source or binaries. The files in [LICENSES](LICENSES/) are not a choice of licenses for the entire repository.
