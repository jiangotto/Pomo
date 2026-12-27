# MI 波形编辑器

直接用桌面 Chrome / Edge 打开 [index.html](../waveform_editor/index.html)，不需要服务器或联网。编辑器只负责 MI 波形的查看、编辑和保存；不提供运行时 LUT 上传或 DTS 初始化序列导出。

## 编辑与保存

1. **打开 MI**：载入标准 `4096×8 / Hex` MI。**新建 MI** 则创建一份 4096 字节的波形，全部为 `11` 高阻。
2. 表格保留 **全部 256 种源灰度 → 目标灰度转换、全部 64 帧**。0 为黑，15 为白；表头和左侧标签随滚动保留。
3. 点选格子，再点 `00 / 01 / 10 / 11` 按钮即可修改。拖动或 Shift 点击可选择矩形区域；键盘 0～3 可设置驱动码，方向键可移动。
4. **撤销 / 重做** 按一次编辑成组操作。快捷键为 Ctrl+Z / Ctrl+Shift+Z（或 Ctrl+Y）。
5. **保存** 写回已通过文件选择器打开的 MI；**另存为**选择新文件。Ctrl+S 保存，Ctrl+Shift+S 另存为。

`00` 公共电压、`01` 负压、`10` 正压、`11` 高阻是四种不同选择。编辑只替换选中格子的两位，不归一化电平码，也不裁掉未使用的帧。

浏览器支持 File System Access API 时，保存使用用户选定的文件句柄。其他浏览器会下载 MI，并在状态栏说明需要在下载对话框选择保存位置；不能直接覆盖原文件。未保存修改会有标记，关闭或更换文件前会提示。

## 将 MI 用于 FPGA

当前 FPGA 只读取与位流一起生成的内置波形，已取消运行期通过 MIPI 上传 LUT 的功能。要更换内置波形，请将编辑后的 MI 放到工程的波形初始化位置，重新生成 `Gowin_SDPB_LUT16` IP，并通过 `LUT_FRAMES` 设置实际阶段数，再综合生成新位流。

## 可选：单文件 HTML

```sh
python Firmware/V2/scripts/waveform_editor/build.py -o mi-waveform-editor.html
# 也可预装一份 MI
python Firmware/V2/scripts/waveform_editor/build.py Firmware/V2/scripts/waveforms/E0470A01/MindReset/raw/gray8_gc16.mi -o mi-waveform-editor.html
```

测试：`python Firmware/V2/scripts/tests/test_waveform_editor.py`。浏览器交互测试为 `tests/test_waveform_editor.cjs`，需要 Playwright 和 Chromium / Edge。
