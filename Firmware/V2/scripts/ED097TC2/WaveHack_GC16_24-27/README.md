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
`00` 保留为不驱动；`11` 按 Pomo 现有 `epdiy_to_mi.py` 的约定归一化为 `00`。
原始数据有 256 个 `11`，全部位于最后一个周期，因此第 38 周期归一化后为全零，仍保留在 39 周期之内。

BRAM 字节地址：`(phase << 6) | (target << 2) | (source >> 2)`。
字节内 2 bit 字段的位移：`2 * (source & 3)`。
保留全部 16 × 16 种转换，包括对角线（同灰阶刷新）。
没有使用上游 `Waveform.bin`，因为上游 `Decoder.pym` 在生成该二进制文件时会将对角线清零。

## 重新生成

在仓库根目录执行：

```powershell
python Firmware/V2/scripts/wavehack_to_mi.py Firmware/V2/scripts/ED097TC2/WaveHack_GC16_24-27/source_data.csv -o Firmware/V2/scripts/ED097TC2/WaveHack_GC16_24-27
```

## 在 V2 启用

1. 将此目录的 `gc16.mi` 复制到 `Firmware/V2/waveform/gc16.mi`。
2. 将 `Firmware/V2/src/defines.vh` 中的 `LUT_FRAMES` 设置为 `6'd39`。
3. 确认 `gowin_prom_lut16.ipc` 的 `MEM_FILE` 指向 `../../waveform/gc16.mi`，在 Gowin 中重新生成 `Gowin_pROM_LUT16` IP，再重新综合和生成 bitstream。
4. 使用会读取 LUT 的刷新模式（例如项目中的 auto LUT 模式 C）；默认纯黑白模式 8 不读取这份灰阶 LUT。

本次只提供转换文件，未修改当前固件的 LUT、默认模式、帧数或面板时序。
转换验证覆盖全部 9984 个驱动状态、CSV/MI 往返及零填充；尚未进行屏幕实测。
周期长度取决于屏幕扫描时序，格式转换不等同于验证原采样时序与当前面板配置一致。
