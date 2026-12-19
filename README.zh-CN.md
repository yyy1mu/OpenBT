# OpenBT

[English](README.md) · [基带 RTL](fpga/rtl.f) · [离线测试](tests/run.sh) · [第三方许可](THIRD_PARTY.md)

OpenBT 从**经典蓝牙基本速率（Bluetooth Classic Basic Rate，BR）基带**起步，目标是让开发者可以研究和修改一个真实蓝牙端点的实现：从无线电采样、625 µs 时隙和跳频，到与另一台设备建立加密连接。后续计划逐步扩展蓝牙功能和支持的硬件平台。

**OmniCore SDR 是首个硬件平台，USB35P 是当前实验版本。** 板端使用 Zynq-7020 + AD9361，通过 CH32H417 与 Linux 上位机通信。OpenBT 作为外设（Peripheral），由单独的 Linux 或 macOS 蓝牙控制器作为中心端（Central）发起连接。FPGA 处理逐时隙收发，ARM 管理链路和配对，Linux 负责用户交互和上层协议。

[![OpenBT USB35P 架构图：AD9361、Zynq FPGA、ARM Cortex-A9 与 Linux 上位机之间的收发及控制通路](docs/images/OpenBT-architecture.png)](docs/images/OpenBT-architecture.svg)

实机已验证 Linux 旧绑定加密重连、L2CAP 双向分片和 HID 键盘识别，未发送按键。下一步是定位约 4 秒后连接停滞的问题，并完成 macOS 首次配对和服务发现。详见[实机状态与限制](#实机状态与限制)。这不是即插即用的通用 USB 蓝牙适配器，也不是通过蓝牙认证的键盘产品。

本仓库是 USB35P 源码快照。ARM 应用和自定义 RTL 保留实测版本，FPGA 沿用 USB32 的冻结位流。主机和测试中的物理设备地址、主机名和历史目录名已替换，构建脚本改用外部工具链路径。**不含可刷写镜像、真实绑定、空口抓包或本地试验日志。**

## 代码入口

| 路径 | 作用 |
| --- | --- |
| [`firmware/app/`](firmware/app/) | ARM CPU0 裸机程序，从 `main.c` 进入。`obc_*` 负责命令、射频控制、链路状态和 ARM/FPGA 交接，`driver/` 为 AD9361 及平台驱动。 |
| [`firmware/sc02/`](firmware/sc02/) | SSP、P-256 和会话派生相关代码及接口。 |
| [`fpga/board-checked/`](fpga/board-checked/) | Vivado 工程、BD、约束、用户 IP 和 ADI IP。时隙、跳频、基带重传及链路 AES-CCM 在 FPGA 内。保留工程的嵌套 IP 目录，避免破坏相对引用。 |
| [`fpga/rtl.f`](fpga/rtl.f) / [`fpga/actual.txt`](fpga/actual.txt) | 88 个项目 RTL 文件；189 项综合输入清单，后者包含由 Vivado 生成的文件。 |
| [`host/linux/`](host/linux/) | USB/HCI 用户态适配、BlueZ 交互、绑定、L2CAP、SDP 和 HID。`mac35.py` 也在 **Linux** 上运行，负责 Mac 作为对端时的板卡控制。 |
| [`host/macos/`](host/macos/) | macOS IOBluetooth 辅助程序。文件名中的 `35m` 是引入版本，并非 ARM 固件版本。 |
| [`tests/`](tests/) | Linux 离线单元测试、原生 C 测试和跨语言模拟。历史测试编号保留以便追踪。 |

## 快速验证（不访问板卡）

在仓库根目录执行。校验清单对应未改动的快照，修改代码后不应再把它当作最新清单。

```bash
# Linux
sha256sum -c SHA256SUMS --quiet
bash tests/run.sh
```

Linux 使用 Bash、GNU coreutils、GCC（含 ASan、UBSan）及 `/usr/bin/python3`（3.10+，需 `dbus`、`gi` 和 Secret 1 类型库）。Debian 系常用包为 `build-essential python3 python3-dbus python3-gi gir1.2-secret-1`。测试脚本在临时目录恢复原来的文件相对位置，退出时清理。依赖历史 USB34R/USB35 私有记录的 3 个用例标记为跳过；没有用伪造的实机记录替代。不要对历史脚本直接使用 unittest 自动发现，部分程序要求参数或预编译模拟器。

```bash
# macOS，需 Xcode Command Line Tools
shasum -a 256 -c SHA256SUMS -s
mkdir -p build
clang -fobjc-arc -framework Foundation -framework IOBluetooth \
  host/macos/mac_usb35m.m -o build/mac_usb35m
build/mac_usb35m --self-test
```

## 构建与版本核对

### ARM CPU0

在 Linux 上准备 Docker、本地已有的兼容 Linux 构建镜像（含 Bash、coreutils 和 SDK 所需运行库）、Xilinx SDK 2018.3 和匹配硬件的 standalone BSP。`XILINX_ROOT` 下应有 `SDK/2018.3/gnu/aarch32/lin/gcc-arm-none-eabi/bin/`；BSP 下应有 `ps7_cortexa9_0/{include,lib}`。以下路径和镜像标签是示例，需替换为实际值。

```bash
export XILINX_ROOT=/opt/Xilinx
export SDK_IMAGE=local/xilinx-runtime:2018.3
export BSP=/absolute/path/to/BSP
manifest="$PWD/firmware/bsp.sha256"
(cd "$BSP" && sha256sum -c "$manifest" --quiet)
bash firmware/link.sh arm01 "$BSP"
sha256sum firmware/arm01/obc.elf
```

构建容器禁用网络，不自动拉取镜像。输出目录必须尚不存在；重复构建请换用 `arm02` 等新目录。`firmware/boot.bif` 指定打包顺序；如已有匹配的 `fsbl.elf` 与 `system_wrapper.bit`，在包含这两个文件、`obc.elf` 和 `boot.bif` 的独立目录中，使用 SDK 2018.3 的 `bootgen -arch zynq -image boot.bif -o BOOT.bin`。不要用其他硬件版本的 BSP、FSBL 或位流混搭。

| USB35P 原始产物 | SHA-256 |
| --- | --- |
| `obc.elf` | `53c802e3a3dd5e2c86164271ac0ca42c0b90804b8684692d33847ce21dc68f8a` |
| `system_wrapper.bit` | `c054db751cd83a2fd720bb682e9350a4449d1eb56d687865b993c7c7a843febd` |
| `fsbl.elf` | `64356ee6fedd5fca15a0f11f65cffa8e9d0ef6b2e6934c830bc79f38da081891` |
| `BOOT.bin` | `f35ca4e4432c7fda964cf08e03877c494e691310d352d32d2b630f74d408fb25` |

### FPGA

目标器件 `xc7z020clg400-2`，顶层 `system_wrapper`。建议使用干净的工作副本，Vivado 会在工程内写入生成文件。加载 Vivado 2018.3 环境后，在 Linux 上执行：

```bash
cd fpga
sha256sum -c adi.sha256 --quiet
xvlog -f rtl.f
cd board-checked
vivado -mode batch -source ../synth.tcl -tclargs preflight
```

预检生成 BD 输出并检查工程配置和输入集合，成功末尾应有 `OBC_SYNTH_PREFLIGHT_PASS 189`。干净工程生成的 `system_util_vector_logic_0_0` 在原工程中编号为 `_0_1`，核对生成 Verilog 后仅模块编号不同，清单采用干净工程编号。不带 `-tclargs preflight` 会重置并启动综合。预检不等于完成布局布线、时序验收或复现位流。USB35P 使用原冻结位流，不必为 ARM 开发重新综合。

## 实机状态与限制

下表记录的是原 USB35P 板卡试验，不是运行离线测试得到的结论。部分诊断消息仍标 `USB35T`，不要仅据此判断启动版本。

| 场景 | 观察结果 |
| --- | --- |
| Linux 旧绑定重连 | Secure Connections 加密重连，`BT_SECURITY=4`、密钥长度 16 字节；80 字节 L2CAP 双向分片重组通过。 |
| Linux HID | SDP（PSM 1）返回 300 + 10 字节；HID Control / Interrupt（PSM 17 / 19）建立，系统报告 `ID_INPUT_KEYBOARD=1`。没有发送按键，不代表按键输入已验证。 |
| 连接保持 | 附加的 20 字节回显前 13 次成功，第 14 次未返回。约 4.19 秒后无进展，随后 `auth-timeout`。观察到 `SET_AFH enabled` 不能证明已切换信道图，也不能认定 AFH 就是根因。 |
| macOS 新配对 | Setup Complete 后有 L2CAP 信令应答；SDP 失败。等待配对 IO 时 `LMP_supervision_timeout`（opcode 55）未分流，返回 `-71`。SSP 未完成。 |

实机路径依赖 BlueZ、libusb 1.0、D-Bus、Secret Service、对应板卡和桥接固件。只在受控环境和已授权设备上测试。示例主机名 `omnicore-lab`，Linux/Mac 对端分别为 `02:00:00:00:00:11`、`02:00:00:00:00:22`，`02:82:00:C0:DE:42` 是固件测试地址。实机需在私有工作副本中核对 `air.py`、`live.py`、各入口的主机限制和 macOS 控制器地址，不要把改过的真实标识提交到仓库。部分历史入口还需要本地试验凭据，不是开箱即用的配对示例。保留人工数字比对、绑定校验和发射停止检查。

第三方来源、许可证和发布边界见 [THIRD_PARTY.md](THIRD_PARTY.md)。
