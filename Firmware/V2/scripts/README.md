# V2 波形与辅助工具

常用入口：直接用 Chrome / Edge 打开 [MI 波形编辑器](waveform_editor/index.html)。
只做两件事：编辑/保存 MI，以及导出 RK3506 开机 LP 初始化 DTS。操作说明见 [编辑器说明](docs/WAVEFORM_EDITOR.md)。

| 目录 | 内容 |
| --- | --- |
| `waveform_editor/` | 离线网页编辑器；`build.py` 可打包为单个 HTML |
| `waveforms/` | 按面板归档的波形、上游来源和转换产物；`epdiy/` 放原始头文件 |
| `converters/` | epdiy、WaveHack 到 MI 的转换脚本 |
| `transport/` | 命令行上传序列生成、DTS 校验、RK3506 运行时发送工具 |
| `display/` | 显示测试图片生成工具 |
| `tests/` | 格式、编辑器与 FPGA 上传回归测试 |
| `docs/` | 编辑器用法、LUT 协议及 Host 接入资料 |

从仓库根目录运行：

```sh
# 可选：打包为单个离线文件
python Firmware/V2/scripts/waveform_editor/build.py -o mi-waveform-editor.html

# 命令行生成初始化序列（网页也可直接导出）
python Firmware/V2/scripts/transport/lut_upload.py Firmware/V2/scripts/waveforms/E0470A01/MindReset/raw/gray8_gc16.mi --frames 30 --select-autolut -o gray8-init.dts

# 回归测试
python Firmware/V2/scripts/tests/test_waveform_editor.py
python Firmware/V2/scripts/tests/test_waveform_codes.py
```

波形样本的移动只改变目录，未改变其字节内容。`Firmware/V2/waveform/` 仍保存 FPGA 工程使用的初始化文件。
