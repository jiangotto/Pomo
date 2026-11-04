# MindReset E0470A01 — Pomo MI 波形

来源：[MindReset/read_pico_firmware](https://github.com/MindReset/read_pico_firmware/tree/6a247cc94420b85c650b32a6b2c063a360070eee/components/e0470_epaper_waveform)

固定提交：`6a247cc94420b85c650b32a6b2c063a360070eee`。
`upstream/` 保存该组件的原始文件；URL 和 SHA-256 见 `source_manifest.json`。
原始代码、波形与派生数据沿用上游 Apache-2.0，见 `upstream/LICENSE`。

## 导出内容

| 目录 | DU 相数 | GC16 相数 | GL16 相数 | 含义 |
|---|---:|---:|---:|---|
| `raw/` | 20 | 48 | 48 | 静态原始表；另含 `gray8_gc16.mi`、`gray8_gl16.mi`，各 30 相 |
| `full/` | 20 | 48 | 48 | `E0470_FULL_WAVEFORM` 初始化后的完整表 |
| `default/` | 20 | 36 | 37 | `E0470_WAVEFORM` 初始化后默认裁剪表 |
| `gray8/` | 20 | 30 | 30 | `E0470_GRAY8_WAVEFORM` 初始化后 8 灰阶表 |
| `follow/` | 8 | — | — | `E0470_FOLLOW_WAVEFORM` 初始化后跟随表 |

共 15 份 `.mi`，每份附一份便于检查的 `.csv`。
某些文件内容相同，仍按上游波形对象分开保留。
`full/gl16.mi` 包含上游初始化时对 15→15 追加的白推；与 `raw/gl16.mi` 不完全相同。
默认版参数严格沿用上游 `erase_max=11, sat_cut=5, white_sat_cut=0, hold=3`。
默认版和 8 灰阶版的 DU 将目标 0–7 映射到黑、8–15 映射到白；原始/full DU 保留源表内容。
`follow/du.mi` 是上游按灰差和黑 7 / 白 8 满推预算生成的表，名称沿用上游，不代表经过校准的 DU4。
这些数据中没有名为 DU4 的波形。

## 格式与验证

- Gowin `#Address_depth=4096`、`#Data_width=8`。
- 地址：`(phase << 6) | (target << 2) | (source >> 2)`。
- 字节内：源灰阶低两位 0、1、2、3 分别存放在 bits 1:0、3:2、5:4、7:6。
- 动作：00 公共电压、01 负压/驱黑、10 正压/驱白、11 高阻 Hi-Z。四种码原样保留，只调整位序，禁止将 11 归一化为 00。
- 原始数据的位序为每字节高位起，与 Pomo 的低位起相反，转换已处理。
- 尾部保持相完整保留，剩余容量填零，不裁掉空相。
- 编译执行未改动的上游 C 初始化/裁剪函数后导出，避免手工重写算法产生差异。
- 每份序列独立解码校验 64×16×16 个动作（包含补零），共 245760 个动作通过。
- 相位数、输出 SHA-256 见 `conversion_manifest.json`。这验证的是转换一致性，不是上板光学效果。

重新导出（需要 Python 和 GCC）：

```powershell
python Firmware/V2/scripts/waveforms/E0470A01/MindReset/convert.py
```

中间可执行文件只放在 Git 忽略的 `.mipi-research/mindreset_waveforms/export/`。

## 在固件中使用

当前只是备选波形导出，没有替换 `Firmware/V2/waveform/gc16.mi` 或修改 RTL/IP。
选定表后，可使用 `lut_upload.py` 生成完整上传序列，并通过 `--frames` 设置实际帧数。
当前工程使用可写 `Gowin_SDPB_LUT16` IP；若要修改上电默认波形，需修改其 IPC 的初始化文件并重新生成，再综合。
协议和使用方法见 [LUT 上传说明](../../../docs/LUT_UPLOAD.md)。
DU 不能仅靠替换 LUT 让当前不查 LUT 的 B 模式变成 DU4。

温区标签按上游保留为 0–50°C；上游完整/默认波形设计帧周期为 11090 µs（约 90 Hz），
follow 用于 FAST 扫描档（上游注明约 7 ms/帧）。不同帧周期下的光学效果需要实测。
