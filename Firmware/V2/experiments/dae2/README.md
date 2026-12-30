# DAE2 板级 SRAM 实验

本目录保存一次针对 GW1NSR-4C-QFN48P 的 Lane 0 低功耗输出驱动实验。仅适用于经过核对的 1216×684 参考布局。模拟电平裕量尚未测定，其他走线、芯片、布局和屏幕需要独立验证。实验产物仅供临时 SRAM 验证，请勿写入 Flash 或纳入正式发版。

帧完成判定、跨时钟同步和 DCS 回读均在 [V2 工程](../../Pomo.gprj) 中实现。这里的 [apply_drive.py](apply_drive.py) 只对已知布局的位流做板级调整。日常构建和仿真无需执行它。

## 复现参考位流

先按[正式构建说明](../../scripts/docs/DSI_ON_DEMAND.md#构建与复核)生成原始 `Pomo.fs`，保留原件。参考输入的 User Code 为 `8E2D`。从仓库根目录单独运行以下离线步骤。

```powershell
python Firmware/V2/experiments/dae2/apply_drive.py tmp/dcs53-new/impl/pnr/Pomo.fs tmp/dcs53-new/DAE2.fs
```

脚本检查器件和完整配置体摘要，修改指定输出驱动位并复核结果，生成 User Code 为 `DAE2` 的独立文件。该命令不会连接硬件。若校验失败，应保留原始位流并重新评估器件、引脚和布局，不要替换校验值强行套用。

现场验证需保留连续 HS 时钟，先确认 LP 回读和帧号推进，再允许主机停扫。无法确认刷新完成时继续扫描。
