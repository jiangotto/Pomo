# ED097TC2 GC16 / 24-27 — Pomo LUT

来源：[Hanley-Yao/WaveHack](https://github.com/Hanley-Yao/WaveHack/tree/main/analysis/ED097TC2/GC16/24-27)。
上游 `source_data.csv` 的 Git blob SHA：`f2048c4fe9b5147e22be1875793eaf91c72a2295`。
面板、模式及温区标签沿用上游目录：ED097TC2 / GC16 / 24-27。

## 文件

- `source_data.csv`：上游采样解析数据，列为 `Start,End,Cycle,Bit 1,Bit 0`。
- `gc16.csv`：Pomo 可读波形表，每行 `source,target,phase0,...,phase38`，共 256 行。
- `gc16.mi`：Gowin 初始化格式，4096 × 8 bit，39 个有效周期，余下 25 个周期补零。

## 映射

`Start` 为旧灰阶，`End` 为目标灰阶；0 为黑，15 为白，不反转灰阶或交换新旧状态。
驱动码由 `(Bit 1 << 1) | Bit 0` 合成，`01` 驱动黑，`10` 驱动白。
四种码必须完整保留：`00` 公共电压、`01` 负压/驱黑、`10` 正压/驱白、`11` 高阻 Hi-Z。公共电压通常约 -1.5 V，负压/正压通常约 -15 V/+15 V，具体取决于面板电源和 VCOM。
原始数据有 256 个 `11`，全部位于最后一个周期，因此第 38 周期是完整的高阻帧（64 个 `FF`），仍属于 39 周期波形，不能作为结束标记。
之前转换脚本错误地把 `11` 改成 `00`；现已修正，并从 `source_data.csv` 重新生成 MI/CSV。使用旧导出数据时需重新生成上传文件。

BRAM 字节地址：`(phase << 6) | (target << 2) | (source >> 2)`。
字节内 2 bit 字段的位移：`2 * (source & 3)`。
保留全部 16 × 16 种转换，包括对角线（同灰阶刷新）。
没有使用上游 `Waveform.bin`，因为上游 `Decoder.pym` 在生成该二进制文件时会将对角线清零。

## 重新生成

在仓库根目录执行：

```powershell
python Firmware/V2/scripts/converters/wavehack_to_mi.py Firmware/V2/scripts/waveforms/ED097TC2/WaveHack_GC16_24-27/source_data.csv -o Firmware/V2/scripts/waveforms/ED097TC2/WaveHack_GC16_24-27
```

## 在 V2 启用

当前 V2 可直接在线上传，无需重新生成 pROM IP。在仓库根目录执行：

```powershell
python Firmware/V2/scripts/transport/lut_upload.py Firmware/V2/scripts/waveforms/ED097TC2/WaveHack_GC16_24-27/gc16.mi --frames 39 --select-autolut -o tmp/gc16-upload.dts
```

将生成的命令序列交给主机驱动发送。协议和运行时切换方法见 [LUT 上传说明](../../../docs/LUT_UPLOAD.md)。默认纯黑白模式 8 不读取这份灰阶 LUT；`--select-autolut` 会附加模式 C 选择命令。转换文件本身没有修改当前上电默认波形或面板时序。

转换验证覆盖全部 9984 个驱动状态、CSV/MI 往返及零填充；尚未进行屏幕实测。
周期长度取决于屏幕扫描时序，格式转换不等同于验证原采样时序与当前面板配置一致。
