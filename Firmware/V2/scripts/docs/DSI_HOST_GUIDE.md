# 从不同 DSI Host 向 Pomo 发送 HS / LP 命令

Pomo 定义的是线上 DSI 包协议。ESP32-P4、其他有 DSI Host 的单片机、Linux SoC 都发送相同的数据；各平台用什么函数/寄存器选择 HS、如何排队发送则由各自 SDK/驱动决定。`~/dsi_cmd --hs ...` 是当前 RK3506 上的工具语法，不是 MIPI 通用命令。

需要 **MIPI DSI Host 发送器**，只有 CSI 摄像头接收器不行。LP 用于上电初始化，在视频/HS 时钟启动前上传；HS 用于默认双 Lane 视频运行期间更新。两者的 Generic 短包/长包协议及上传文件相同；具备 DSI 接口不代表 SDK 已开放所需发包接口。

## 只需要对照三个设置

| 设置 | Pomo 当前要求 | 常见误区 |
|---|---|---|
| 包类型 | Generic Short Write 2 parameters `DT=0x23`；Generic Long Write `DT=0x29` | 用 DCS `DT=0x15/0x39` 代替，FPGA 不会按当前协议处理 |
| 命令速度 | 一次上传中的短包、长包统一选 HS 或 LP | 视频是 HS，命令仍可能默认 LP；不能只改短包或只改长包的速度 |
| 发送时机 | LP：上电初始化，视频之前；HS：视频运行期间 | LP 无需 HS 时钟；HS 更新不能通过切换 Host 模式打断视频 |

本协议使用 VC=0，不请求 ACK，不开启 BTA/读回等待；当前 FPGA 没有命令确认返回通路。Host 生成包头 ECC、长包 Word Count 和 CRC16。每个包发送完成之后再执行规定延时，不要让别的任务在一次上传中插入其他控制命令，也不要同时切换显示电源/模式或挂起 DSI Host。

`DT=0x29` 是 Generic Long Write 包类型；DCS 的命令字节 `0x29`（显示开启）不是同一回事。短包的两个数据字节在 DSI 头部，不应额外附加一个长度字节。

## 发送一条普通控制命令

例如选择 AUTO LUT，任何平台都应产生：

```text
传输 = HS（这类普通控制也支持 LP）
虚拟通道 = 0
包类型 = Generic Short Write, 2 parameters（0x23）
Data0 = 0x50
Data1 = 0x0C
```

其他控制的两个数据字节：`51 00` 面板待机、`51 01` 面板开启、`52 A5` 重新初始化。发送 `50 0C` 只选择 RAM 中的波形，不会上传新数据。

AUTO LUT 仍能在跨黑白半区时快速响应。已处于黑或白的像素在同半区变化时直接排队，同半区的新目标会覆盖待播目标。全屏连续 60 个输入帧没有新活动后，待更新像素统一开始灰阶刷新，按当前 LUT 的实际帧数完整播放。内置波形的反向驱动仍可能造成可见亮度变化。

`50 0E` 选择 Pure LUT。像素直接从已完成灰阶按 LUT 过渡到锁存的目标灰阶，新画面在当前轮波形结束后才能进入下一轮。RK3506 的 HS 命令为 `~/dsi_cmd --hs 0x50 0x0e`。刷新时保持视频运行，待波形结束后再发送会触发 HS 重训、待机或 LUT 上传的命令。详见 [LUT 上传协议](LUT_UPLOAD.md)。

## 完整替换 LUT

例如 30 帧：以下每一行统一使用所选 HS 或 LP，帧数以十六进制发送（30 = `1E`）。

| 顺序 | DT | 发送数据 | 包完成后等待 |
|---|---|---|---|
| BEGIN | `23` | `60 A6` | 50 ms |
| 设置实际帧数 | `23` | `61 1E` | 至少 1 ms（现有工具的保守间隔） |
| 上传数据 | `29` | 按 MI 地址顺序，每个字节连续重复四次 | 每包 1 ms |
| COMMIT | `23` | `63 00` | 50 ms |
| 可选：启用 AUTO LUT | `23` | `50 0C` | 10 ms |

上传原始 4096 字节，展开后共 16384 字节长包 payload。例如 MI 的前两个字节为 `12 AB`，线上数据就是 `12 12 12 12 AB AB AB AB`。推荐每包 16 个 MI 字节（64 字节 payload），共 256 个长包。SDK 在每包开始、结束时如何装 FIFO 属于本机驱动实现；应用不能将原始 4096 字节一次塞入未确认容量的 FIFO。

工作台导出的上传 BIN/DTS 是 `[DT,延时ms,payload长度,payload...]` **文件记录**。发送时取出 DT 和 payload，再等待记录中的延时；不能把整个记录直接作为 DSI payload。错误后停止，重新 BEGIN 完整上传，不从中间地址续传。提交没有返回确认，Host API 成功仅表示其发送流程完成。

波形码 `00/01/10/11` 分别为公共电压/负压/正压/高阻，必须全部保留；全 `FF` 帧也可能是合法高阻帧。实际播放帧数必须从来源获知，不能用全零或全 `FF` 帧推断结束。

## Linux SoC：从 DRM 的 Generic Write 接口接入

在面板或桥接驱动里使用 `mipi_dsi_generic_write()`，它按长度选择 Generic 包：2 字节选 `0x23`，大于 2 字节选 `0x29`。HS 会话清除 `MIPI_DSI_MODE_LPM`，LP 会话设置该标志；公共辅助函数会据此设置消息的 LP 选项。操作与其他 DSI 访问及休眠/唤醒互斥，结束后恢复原状态。

这是内核 API，应用层如何调用由驱动提供的入口决定，不存在一条适用于所有 Linux SoC 的 shell 指令。还需检查相应 Host 的 `transfer` 实现是否能在持续视频中发送 HS Generic 包。RK3506 的 `/dev/mem` 基地址、DW-DSI 寄存器操作不能直接移植到其他 SoC。

依据：[Linux Generic Write 实现](https://github.com/torvalds/linux/blob/master/drivers/gpu/drm/drm_mipi_dsi.c)、[DSI 消息与 Host 接口定义](https://github.com/torvalds/linux/blob/master/include/drm/drm_mipi_dsi.h)。具体应对照设备使用的内核版本。

## ESP32-P4：区分 DBI 公共 API 和底层指定 DT 的接口

以官方 **ESP-IDF v5.5.1** 为例，DSI DBI 的 `esp_lcd_panel_io_tx_param()` 调用 DCS 命令发送函数，而创建 DBI IO 时将命令速度设为 LP，并开启命令 ACK。直接用常见 LCD 初始化写法不符合本协议。

驱动接入的方向：

1. 查找支持指定 DT 的 Generic 短包/长包接口。该版本 HAL 提供 `mipi_dsi_hal_host_gen_write_short_packet()` 和 `mipi_dsi_hal_host_gen_write_long_packet()`，可指定 `0x23/0x29`，作为驱动适配入口。
2. 将 **Generic 两参数短写**及 **Generic 长写**统一设为所选 HS 或 LP；不要只改 DCS 的速度选择。不要请求命令 ACK/BTA。短包的头部数据低字节是寄存器，高字节是值，例如 `50 0C` 对应头部数据 `0x0C50`。
3. LP 在 DPI 视频启动前发送；HS 在 DPI 视频运行时发送。保证包顺序、FIFO 超时处理及发送完成后的延时。HAL 返回不代表已全部上线路，按该版本 Host 状态判断完成。

上述 HAL/LL 是版本相关的底层接口；它们需要驱动持有的真实 HAL 上下文。公共 `bus` 句柄是 opaque 对象，不能假装可直接当作 HAL 使用。DPI 配置的 `disable_lp` 或强制时钟 Lane 保持 HS，不等于 Generic 命令已经选了 HS。若 SDK 未提供公共接口，就需要在驱动层开放这项能力；这不是换一条 `tx_param` 调用能解决的问题。

依据：[v5.5.1 DBI 实现](https://github.com/espressif/esp-idf/blob/v5.5.1/components/esp_lcd/dsi/esp_lcd_panel_io_dbi.c)、[v5.5.1 HAL 指定 DT 的接口](https://github.com/espressif/esp-idf/blob/v5.5.1/components/hal/mipi_dsi_hal.c)、[ESP32-P4 DSI 官方文档](https://docs.espressif.com/projects/esp-idf/en/latest/esp32p4/api-reference/peripherals/lcd/dsi_lcd.html)。这是基于官方源码的接入指导，尚未在 ESP32-P4 板上验证。

## LP 能否替换波形？

**烧录 2026-10-25 新实现后可以。** LP 从 Lane 0 接收 Generic 长包，与 HS 使用相同上传文件、寄存器及四份编码；每个长包线上负载上限为 64 字节。模式、电源、重新初始化短命令仍支持 LP。

LP 接收和共用 loader/RAM 写端口都由系统时钟驱动，因此可以在 HS 时钟完全停止时初始化。运行期间使用 HS。传输中不能混用 HS/LP 或插入其他控制任务。LP 建议低码率起步，Mark/Space 各电平至少保持约 3 个 27 MHz 系统时钟周期；物理链路和设备 SDK 仍需实测。

RK3506 现有发送器新增 `--lp`：`~/dsi_lut_upload --lp ~/waveform-upload.bin`。HS 用 `--hs`，无参数仍默认 HS。这里修改的是 Host 的发包速度，同一份 BIN 不需要重新编码。C 工具的寄存器地址仍只适用于 RK3506。
