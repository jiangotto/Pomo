# 从不同 DSI Host 向 Pomo 发送 HS / LP 短命令

Pomo 定义的是线上 DSI 短包协议。ESP32-P4、其他有 DSI Host 的单片机、Linux SoC 都发送相同的数据；各平台用什么函数/寄存器选择 HS、如何排队发送则由各自 SDK/驱动决定。`~/dsi_cmd --hs ...` 是当前 RK3506 上的工具语法，不是 MIPI 通用命令。

需要 **MIPI DSI Host 发送器**，只有 CSI 摄像头接收器不行。LP 用于上电初始化；HS 用于视频运行期间更新。运行期 LUT 上传已经移除，FPGA 不再接收 `0x29` 波形数据，也不处理 `60`、`61`、`63` 上传控制命令；当前只使用与位流一起生成的内置波形。

## 只需要对照三个设置

| 设置 | Pomo 当前要求 | 常见误区 |
|---|---|---|
| 包类型 | Generic Short Write 2 parameters `DT=0x23` | 用 DCS `DT=0x15/0x39` 代替；FPGA 不按当前协议处理 |
| 命令速度 | 模式下可统一选 HS 或 LP；视频运行期用 HS | 视频运行时仍让命令默认走 LP |
| 发送时机 | LP：上电初始化，视频之前；HS：视频运行期间 | 为发包切换 Host 到 command mode，会打断视频包序列 |

上述写命令使用 VC=0，不请求 ACK 或 BTA。帧间状态读取单独使用 LP DCS 53 和 BTA。Host 生成包头 ECC。不要让电源、重初始化或模式切换任务并发插入；也不要通过停止 Host 时钟或切到 command mode 来“暂停”显示。

Generic Long Write（`DT=0x29`）不承载任何 Pomo 功能；`0x29` 作为 DCS 的命令字节（显示开启）也不是 Generic Long Write。短包的两个数据字节在 DSI 头部，不应额外附加长度字节。

## 发送一条普通控制命令

例如选择 AUTO LUT，任何平台都应产生：

```text
传输 = HS（上电时可用 LP）
虚拟通道 = 0
包类型 = Generic Short Write, 2 parameters（0x23）
Data0 = 0x50
Data1 = 0x0C
```

其他控制的两个数据字节：`51 00` 面板待机、`51 01` 面板开启、`52 A5` 重新初始化。发送 `50 0C` 只选择位流内置的 Auto LUT 波形，不会上传或修改 LUT。

发出 `51 00` 后应继续保持视频，给 FPGA 留出完成中性锁存的帧。具体见[主机关屏顺序](EPD_GATE.md#主机关屏)。

AUTO LUT 仍能在跨黑白半区时快速响应。已处于黑或白的像素在同半区变化时直接排队，同半区的新目标会覆盖待播目标。全屏连续 60 个输入帧没有新活动后，待更新像素统一开始灰阶刷新，按内置 LUT 的实际帧数完整播放。内置波形的反向驱动仍可能造成可见亮度变化。

`50 0E` 选择 Pure LUT。像素直接从已完成灰阶按内置 LUT 过渡到锁存的目标灰阶，新画面在当前轮波形结束后才能进入下一轮。RK3506 的 HS 命令为 `~/dsi_cmd --hs 0x50 0x0e`。刷新时保持视频运行；待机、重新初始化等仍会让现有波形停止，并走显式清屏流程。

## 运行期 LUT 上传已移除

以前通过 `60 A6`、`61 NN`、Generic Long Write 数据和 `63 00/0C` 在线替换波形的方式不再受支持。发送这些包不会写入 LUT、切换模式或使 LUT 失效；Host 工具和文档已删除。

要替换内置波形，需要离线编辑 MI，更新工程的 `Gowin_SDPB_LUT16` 初始化文件和 `LUT_FRAMES`，再重新生成 FPGA 位流。

## Linux SoC：从 DRM 的 Generic Write 接口接入

在面板或桥接驱动里使用 `mipi_dsi_generic_write()`，两字节消息会生成 Generic Short Write `0x23`。HS 会话清除 `MIPI_DSI_MODE_LPM`，LP 会话设置该标志；公共辅助函数会据此设置消息的 LP 选项。操作与其他 DSI 访问及休眠/唤醒互斥，结束后恢复原状态。

这是内核 API，应用层如何调用由驱动提供的入口决定，不存在一条适用于所有 Linux SoC 的 shell 指令。还需检查相应 Host 的 `transfer` 实现是否能在持续视频中发送 HS Generic 短包。RK3506 的 `/dev/mem` 基地址、DW-DSI 寄存器操作不能直接移植到其他 SoC。

依据：[Linux Generic Write 实现](https://github.com/torvalds/linux/blob/master/drivers/gpu/drm/drm_mipi_dsi.c)、[DSI 消息与 Host 接口定义](https://github.com/torvalds/linux/blob/master/include/drm/drm_mipi_dsi.h)。具体应对照设备使用的内核版本。

## ESP32-P4：区分 DBI 公共 API 和底层指定 DT 的接口

以官方 **ESP-IDF v5.5.1** 为例，DSI DBI 的 `esp_lcd_panel_io_tx_param()` 调用 DCS 命令发送函数，而创建 DBI IO 时将命令速度设为 LP，并开启命令 ACK。直接用常见 LCD 初始化写法不符合本协议。

驱动接入的方向：

1. 查找支持指定 DT 的 Generic 短包接口。该版本 HAL 提供 `mipi_dsi_hal_host_gen_write_short_packet()`；用 `0x23` 发送两参数短包。
2. 将 Generic 短写设为所需 HS 或 LP；不要请求命令 ACK/BTA。短包两个数据字节的低字节是寄存器，高字节是值，例如 `50 0C` 对应头部数据 `0x0C50`。
3. 保证包顺序、FIFO 超时处理及发送完成后的延时。HAL 返回不代表已全部上线路，按该版本 Host 状态判断完成。

上述 HAL/LL 是版本相关的底层接口；它们需要驱动持有的真实 HAL 上下文。公共 `bus` 句柄是 opaque 对象，不能假装可直接当作 HAL 使用。DPI 配置的 `disable_lp` 或强制时钟 Lane 保持 HS，不等于 Generic 命令已经选了 HS。若 SDK 未提供公共接口，就需要在驱动层开放这项能力；这不是换一条 `tx_param` 调用能解决的问题。

依据：[v5.5.1 DBI 实现](https://github.com/espressif/esp-idf/blob/v5.5.1/components/esp_lcd/dsi/esp_lcd_panel_io_dbi.c)、[v5.5.1 HAL 指定 DT 的接口](https://github.com/espressif/esp-idf/blob/v5.5.1/components/hal/mipi_dsi_hal.c)、[ESP32-P4 DSI 官方文档](https://docs.espressif.com/projects/esp-idf/en/latest/esp32p4/api-reference/peripherals/lcd/dsi_lcd.html)。这是基于官方源码的接入指导，尚未在 ESP32-P4 板上验证。

## LP 短命令

LP 从 Lane 0 接收 Generic Short Write，系统时钟驱动，因此可在 HS 时钟完全停止时初始化。模式、电源和重新初始化短命令支持 LP；运行期仍建议使用 HS。LP 建议低码率起步，Mark/Space 各电平至少保持约 3 个 27 MHz 系统时钟周期；物理链路和设备 SDK 仍需实测。

LP 还接收最大返回长度和 DCS 状态读请求。长包接收接口不连接业务后端，运行期 LUT 上传不支持 HS 或 LP。

## 页面静止后按需发送视频帧

页面静止后停止重复 Video Mode 帧时，首版采用 Clock Lane 连续 HS、Data Lane 在完整帧后
回 LP11 的方案，不需要新增 DSI 暂停命令。Linux 侧入口、完成判定和恢复边界见
[DSI 按需视频传输](DSI_ON_DEMAND.md)。
