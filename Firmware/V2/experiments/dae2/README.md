# DAE2 开发板专用位流

本目录保存针对 GW1NSR-4C-QFN48P 的 Lane 0 低功耗输出驱动实验。仅适用于经过核对的 1216×684 参考布局。模拟电平裕量尚未测定，其他走线、芯片、布局和屏幕需要独立验证。仅一块已通过回读与停扫测试的 Pomo 开发板获准固化。其他板卡限 SRAM 验证，通用发行包不包含此位流。

帧完成判定、跨时钟同步和 DCS 回读均在 [V2 工程](../../Pomo.gprj) 中实现。这里的 [apply_drive.py](apply_drive.py) 只对已知布局的位流做板级调整。

## Gowin IDE 默认构建

重新打开 `Firmware/V2/Pomo.gprj`，运行包含综合和布局布线的完整构建。Gowin 1.9.12 的综合前脚本 `scripts/build/pomo_pre.tcl` 会调用 PATH 中的 Python 3.8+。它清除上次的专用文件，启动限时四分钟的任务，等待本轮位流和时序报告生成。完整配置体校验通过才会在原文件旁生成专用文件。

| 文件 | 用途 |
| --- | --- |
| `impl/pnr/Pomo.fs` | Gowin 原始输出，参考构建的 UserCode 为 `8E2D` |
| `impl/pnr/Pomo-DAE2.fs` | 本开发板用于 LP 回读的版本，编程器需手动选中该文件 |
| `impl/Pomo-DAE2.log` | 查看 Ready 或跳过原因 |

仅重跑布局布线不触发综合前脚本。此时请运行一次完整构建，或按下文手工生成并核验本轮产物。修改 RTL、约束、工具版本或屏幕配置都可能改变布局。未知布局不会自动调整。脚本不会更改原始文件、控制下载器或烧录 Flash。

## 复现参考位流

先按[正式构建说明](../../scripts/docs/DSI_ON_DEMAND.md#构建与复核)生成原始 `Pomo.fs`，保留原件。参考输入的 User Code 为 `8E2D`。从仓库根目录单独运行以下离线步骤。

```powershell
python Firmware/V2/experiments/dae2/apply_drive.py tmp/dcs53-new/impl/pnr/Pomo.fs tmp/dcs53-new/DAE2.fs
```

脚本检查器件和完整配置体摘要，修改指定输出驱动位并复核结果，生成 User Code 为 `DAE2` 的独立文件。该命令不会连接硬件。若校验失败，应保留原始位流并重新评估器件、引脚和布局，不要替换校验值强行套用。

现场验证需保留连续 HS 时钟，先确认 LP 回读和帧号推进，再允许主机停扫。无法确认刷新完成时继续扫描。
