# Pomo V2 的 Lane 0 LP 驱动增强

## 在 Gowin IDE 中使用

打开 [Pomo.gprj](../../Pomo.gprj)，执行包含综合和布局布线的完整构建。等 `impl/Pomo-LP.log` 写出 `Ready` 后，在编程器中选择 `impl/pnr/Pomo-LP.fs`。以后改显示逻辑仍选同一文件。

| 文件 | 用途 |
|---|---|
| `impl/pnr/Pomo.fs` | Gowin 原始输出，始终保留 |
| `impl/pnr/Pomo-LP.fs` | 当前开发板的 Lane 0 增强版，成功校验后生成 |
| `impl/Pomo-LP.log` | 原始与增强版 UserCode、文件 SHA256、完成状态或跳过原因 |

旧目录名 `dae2` 仅沿用历史路径。文件名不再绑定某个 UserCode。当前参考工程生成 `29F8 → 76AD`，早期工程为 `8E2D → DAE2`。普通 RTL 更新导致 UserCode 变化时无需登记新值。UserCode 是默认构建校验和，不能唯一标识版本。

[综合前脚本](../../scripts/build/pomo_pre.tcl) 使用 PATH 中的 Python 3.8+，清理旧的增强副本并启动[后台检查](ide_build.py)。它只等待本轮生成的原始位流、布局布线日志、引脚报告和时序报告，最长四分钟。Gowin 报错、超时、文件被替换或任务被新一轮构建取代时不会发布旧文件。整个过程不连接下载器，不改原始输出，不写 Flash。

**只重新运行布局布线不会触发综合前脚本。** 此时先前的增强文件可能已经过期。优先运行一次完整构建。也可在确认报告与原始位流属于同一轮构建后，从仓库根目录单独执行以下命令。手动命令成功时更新目标文件，失败时保留原文件。

```powershell
python Firmware/V2/experiments/dae2/apply_drive.py Firmware/V2/impl/pnr/Pomo.fs Firmware/V2/impl/pnr/Pomo-LP.fs
```

## 适用范围

[转换程序](apply_drive.py) 针对 GW1NSR-4C-QFN48P 和 Gowin 1.9.12 build 82029 的未压缩、未加密、启用 CRC 且使用默认 UserCode 的输出。只支持本工程已验证的帧格式。更换器件、引脚、局部配置、工具版本或文件格式时需要重新验证对应条件。检查失败请查看日志，避免手改校验值。

- 从布局报告确认 Lane 0 的 P/N 对应 48/47 脚、IOT11 A/B、双向 MIPI、1.2 V、无上拉下拉和无内部差分终端。时序报告须同时满足 setup、hold 零违例。
- 读取 IOT11 对应的 4 × 60 位局部配置，与开发板上已经验证的配置核对。仅修改两根引脚对应的 8 个驱动配置位，拒绝重复处理。
- 转换前后核对命令、每帧 CRC 和整体校验和。用前 494 个主配置帧重新计算默认 UserCode，后续 256 个 BSRAM 初值帧只检查 CRC。算法参考 [Apicula 的 GW1/2 打包实现](https://github.com/YosysHQ/apicula/blob/master/apycula/gowin_pack.py) 和 [FS 帧读取实现](https://github.com/YosysHQ/apicula/blob/master/apycula/bslib.py)。实际运行仅使用 Python 标准库。

引脚驱动调整只在现有 Pomo 开发板上验证，模拟电平裕量尚未测定。构建通过不代表新版本已经通过实板验证。新版本先用 SRAM，保持连续 HS 时钟，确认 DCS 53 回读、帧号推进和停扫恢复。回读失败时主机继续扫描。
