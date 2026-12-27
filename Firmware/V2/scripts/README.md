# V2 波形与辅助工具

常用入口：直接用 Chrome / Edge 打开 [MI 波形编辑器](waveform_editor/index.html)。
用于离线编辑/保存 MI；运行期 LUT 上传与 DTS 上传序列导出已移除。操作说明见 [编辑器说明](docs/WAVEFORM_EDITOR.md)。

| 目录 | 内容 |
| --- | --- |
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
