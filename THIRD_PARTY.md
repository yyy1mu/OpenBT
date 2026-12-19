# 来源与分发边界

USB35P 基于 OmniCore-SDR 硬件工程。此处按来源列出第三方材料，不为整个仓库指定统一许可证。原文件头、版权声明和适用的许可条件继续有效。对外分发前请核实衍生作品许可、对应源码提供义务及工具生成文件的分发权。

| 范围 | 来源和注意事项 |
| --- | --- |
| 板级工程、基础 IP、启动和链接配置 | [OmniCore-SDR-Firmware，c74f44df034f](https://github.com/Liren66/OmniCore-SDR-Firmware/tree/c74f44df034fc89c858ed7003a235f7039aba67a)。上游仓库的 [GPL v3 文本](LICENSES/OmniCore-GPL-3.0.txt) 随附；此快照包含对板级工程的修改，不是上游原版。 |
| `fpga/board-checked/ip_repo/adi/` | [Analog Devices HDL](https://github.com/analogdevicesinc/hdl)。本工程保留实际使用的版本及本地修改，不应直接换成最新上游。按每个文件声明适用 [GPL v2](LICENSES/GPL-2.0.txt) 或 [ADI BSD](LICENSES/ADI-BSD.txt) 等条款。[ADI BSD 原文](https://github.com/analogdevicesinc/hdl/blob/main/LICENSE_ADIBSD) 含器件使用限制。 |
| `firmware/app/driver/` | Analog Devices AD9361 驱动及平台适配。以各文件头为准，部分明确要求软件运行于 ADI 器件上或直接连接该器件。目标硬件为 AD9361。 |
| `firmware/sc02/` 中带 Mbed TLS 声明的代码 | [Mbed TLS 3.6.5](https://github.com/Mbed-TLS/mbedtls/tree/mbedtls-3.6.5) 的 p256-m 等。`src/offline_p256.c` 为修改版，文件头标明省略 PSA RNG 并替换平台清零函数。对应 SPDX 为 `Apache-2.0 OR GPL-2.0-or-later`，见 [Apache 2.0](LICENSES/Apache-2.0.txt) 和 [GPL v2](LICENSES/GPL-2.0.txt)。 |
| Xilinx / AMD 及 Apple 开发环境 | 工程保留部分工具生成的项目文件、封装及链接配置，详见下文。未打包 Vivado、SDK、预编译库、BSP、FSBL、IP 输出目录或 Apple 框架。 |

## OpenBT 发布前需要区分的三类授权

- **OmniCore 衍生部分。** 上游使用 GPLv3。按第 4–6 节，分发修改版源码需保留相关声明、附许可证、明确修改及日期，并按 GPLv3 授权受其约束的整个衍生作品。分发目标码还要按规定提供对应源码。独立作品仅在同一仓库汇集，不自动适用同一许可。是否属于独立作品取决于实际组合方式，而不是目录名。
- **ADI 器件相关部分。** [axi_ad9361.v](fpga/board-checked/ip_repo/adi/axi_ad9361/axi_ad9361.v) 列出 GPL 第 2 版或 ADI 专用 BSD；[ad9361.c](firmware/app/driver/ad9361.c) 自带器件限制，不能假定也有 GPL 选项。ADI BSD 允许有条件地分发源码和二进制，需按规定保留或随附版权、条件及免责声明，不得擅用名称背书，运行需使用或直接连接 ADI 器件。不要将其视为普通 BSD。仅限 GPLv2 与 GPLv3 [不能直接合并为同一程序](https://www.gnu.org/licenses/rms-why-gplv3.en.html)；ADI BSD 的器件限制也不能直接附加给 GPLv3 覆盖的整体。需逐项确认组合和授权，特别是移植到非 ADI 硬件时。
- **Xilinx 工具与组件。** 依据 Vivado 2018.3 安装包 `.xinstall/Vivado_2018.3/data/unified_xilinx_eulas.txt` 第 3(a)(3) 节，指定可分发组件须转换成规定的机器可执行形式（如位流或驱动目标码），或接收方持有相同软件的有效许可；均限用于编程 Xilinx 器件。另行付费的 IP 不在这项授权内。该条款不自动覆盖所有用户编写的 RTL，也不等于授权公开工具附带的全部源码。

当前快照中 [Vivado 工程](fpga/board-checked/OmniCore-SDR-Firmware.xpr)、[顶层封装](fpga/board-checked/OmniCore-SDR-Firmware.srcs/sources_1/bd/system/hdl/system_wrapper.v) 和 [链接脚本](firmware/app/lscript.ld) 带有 Xilinx 版权行。仅凭版权行无法判定它们是否属于上述可分发组件。公开前需结合工具及 IP 许可逐项确认；不确定的厂商内容宜改为由使用者在有授权的环境中生成。

`LICENSES/` 是第三方文本汇总，不是对 OpenBT 原创部分的统一授权。此快照未包含第三方私有蓝牙协议栈源码、厂商工具镜像或板卡固件二进制。
