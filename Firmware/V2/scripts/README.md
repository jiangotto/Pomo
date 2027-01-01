# V2 波形与辅助工具

常用入口：直接用 Chrome / Edge 打开 [MI 波形编辑器](waveform_editor/index.html)。
用于离线编辑/保存 MI；运行期 LUT 上传与 DTS 上传序列导出已移除。操作说明见 [编辑器说明](docs/WAVEFORM_EDITOR.md)。

| 目录 | 内容 |
| --- | --- |
| [`build/`](build/) | 复制 Gowin 工程输入并生成独立构建目录，默认保留原始位流 |
| `waveform_editor/` | 离线网页编辑器；`build.py` 可打包为单个 HTML |
| `waveforms/` | 按面板归档的波形、上游来源和转换产物；`epdiy/` 放原始头文件 |
| `converters/` | epdiy、WaveHack 到 MI 的转换脚本 |
| `display/` | 显示测试图片生成工具 |
| `tests/` | 格式、编辑器与 FPGA 显示功能回归测试 |
| `docs/` | 编辑器用法、DSI Host 短命令和按需视频帧接入资料 |

从仓库根目录运行：

```sh
# 可选：打包为单个离线文件
python Firmware/V2/scripts/waveform_editor/build.py -o mi-waveform-editor.html

# 回归测试
python Firmware/V2/scripts/tests/test_waveform_editor.py
python Firmware/V2/scripts/tests/test_waveform_codes.py
```

波形样本的移动只改变目录，未改变其字节内容。`Firmware/V2/waveform/` 保存 FPGA 工程使用的内置初始化文件；修改它之后需重新生成 LUT IP 并综合。

## 构建和回读测试

改屏、改 MIPI 时序或验证关屏时，先读 [CKV 脉宽与 Source 锁存](docs/EPD_GATE.md)，其中列出了检查命令和实板验证范围。

正式工程入口是 [Pomo.gprj](../Pomo.gprj)。[命令行构建说明](docs/DSI_ON_DEMAND.md#构建与复核)涵盖工程副本、屏幕参数和时序检查。LP 回读和帧状态逻辑直接编入工程。完整构建保留原始位流，为通过引脚和时序校验的构建另存 [开发板专用位流 Pomo-LP.fs](../experiments/dae2/README.md)。仿真和回归测试无需此文件。

从仓库根目录运行以下测试。默认使用 Windows 上的 ModelSim 2020.4 和 Gowin 1.9.12 GW1N 仿真库。CRC 对照测试需要本地 Git 历史中包含 `062a5c5`。

```powershell
python Firmware/V2/scripts/tests/test_dcs_status.py
python Firmware/V2/scripts/tests/test_hs_crc.py
python Firmware/V2/scripts/tests/test_on_demand_b2p.py
python Firmware/V2/scripts/tests/test_mipi_pixel_fifo.py
```
