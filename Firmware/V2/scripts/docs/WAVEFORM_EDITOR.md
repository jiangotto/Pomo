# MI 波形编辑器

> 当前 FPGA 已取消 LP 上传 LUT，仅保留 HS 上传。编辑器的 MI 编辑、保存功能保留；现有导出的 LP LUT 初始化序列不能在当前固件中用于修改 LUT，请勿加入 `panel-init-sequence`。LP 通用长包接收接口不连接 LUT。

直接用桌面 Chrome / Edge 打开 [index.html](../waveform_editor/index.html)，不需要服务器或联网。
页面只提供 MI 编辑和初始化 DTS 导出。

## 编辑与保存

1. **打开 MI**：载入标准 `4096×8 / Hex` MI。**新建 MI** 则创建一份 4096 字节的波形，全部为 `11` 高阻。
2. 表格保留 **全部 256 种源灰度 → 目标灰度转换、全部 64 帧**。0 为黑，15 为白；表头和左侧标签随滚动保留。
3. 点选格子，再点 `00 / 01 / 10 / 11` 按钮即可修改。拖动或 Shift 点击可选择矩形区域；键盘 0～3 可设置驱动码，方向键可移动。
4. **撤销 / 重做** 按一次编辑成组操作。快捷键为 Ctrl+Z / Ctrl+Shift+Z（或 Ctrl+Y）。
5. **保存** 写回已通过文件选择器打开的 MI；**另存为**选择新文件。Ctrl+S 保存，Ctrl+Shift+S 另存为。

`00` 公共电压、`01` 负压、`10` 正压、`11` 高阻是四种不同选择。编辑只替换选中格子的两位，不归一化电平码，不裁掉未播放的尾部。

浏览器支持 File System Access API 时，保存使用用户选定的文件句柄。其他浏览器会下载 MI，并在状态栏说明需要在下载对话框选择保存位置；不能直接覆盖原文件。未保存修改会有标记，关闭或更换文件前会提示。

## 导出 RK3506 开机初始化 DTS

填写 **播放帧数 1～64**，按需设置 **数据包后延迟（0～255 ms，默认 10 ms）**，点击 **导出初始化 DTS**。MI 不记录可靠的播放帧数，重新打开 MI 后需要重新填写；较暗的后续列仍可编辑并会完整保存。

导出的 `*-init.dts` 是一个 `panel-init-sequence` 属性片段，放在现有的 panel 节点中，替换旧的同名初始化属性。它不是独立板级设备树，不会覆盖你的节点名、时序、供电 GPIO 或 Lane 配置。

顺序固定为：

- `0x23 / 60 A6`：开始上传，等待 50 ms。
- `0x23 / 61 NN`：设置实际播放帧数，等待 10 ms。
- 256 个 `0x29` 长包：每包 16 个 MI 字节，每字节连续重复四次，线上负载 64 字节；每包发送后按页面设置等待（默认 10 ms）。
- `0x23 / 63 00`：提交，等待 50 ms。

导出只上传并提交波形，**不切换显示模式**。如需开机保持 FASTGREY，可自行在提交之后追加 `23 0a 02 50 0b`；之后仍可用原命令切换 AUTO LUT。

默认 256 个数据包累计等待 2.56 秒，不含实际传输和控制命令的等待。比如 `23 0a 02 50 0b` 中，`0a` 是发送后等待 10 ms，`02` 是两个 payload 字节；这些字段都按十六进制导出。

使用支持 LP 长包上传的新 FPGA 位流。沿用已能发送 `0x23` 短命令的 LP 初始化配置；DTS 记录头本身不选择 HS/LP。若要检查 Host 设置，LP 对应 `MIPI_DSI_MODE_LPM`，不要用猜测的数值覆盖现有 `dsi,flags`。

记录格式为 `DT / 发送后延时 ms / payload 字节数 / payload`，对应 Rockchip 的 [panel-simple 驱动](https://github.com/rockchip-linux/kernel/blob/develop-5.10/drivers/gpu/drm/panel/panel-simple.c)。`0x29` 是 Generic Long Write 数据类型，ECC/CRC 由 Host 添加。

## 可选：单文件 HTML

```sh
python Firmware/V2/scripts/waveform_editor/build.py -o mi-waveform-editor.html
# 也可预装一份 MI 和已知帧数
python Firmware/V2/scripts/waveform_editor/build.py Firmware/V2/scripts/waveforms/E0470A01/MindReset/raw/gray8_gc16.mi --frames 30 -o mi-waveform-editor.html
```

测试：`python Firmware/V2/scripts/tests/test_waveform_editor.py`。浏览器交互测试为 `tests/test_waveform_editor.cjs`，需要 Playwright 和 Chromium / Edge。
