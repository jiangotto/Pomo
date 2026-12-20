# V2：通过 DSI 0x29 实时上传 LUT

> 当前固件仅允许 HS 上传 LUT。LP 保留上电短命令及通用 `0x29` 长包接收接口，但长包接口未连接业务后端，LP 的 `60/61/63` 也不会操作 LUT。此前 LP 上传失败的实验位流不再作为解决方案。HS 与 LP 接收均校验 payload CRC16；DSI Host 自动生成 CRC，主机工具不能把 CRC 作为负载追加。

当前实验实现用于默认 **双 Lane** 配置：LP 用于上电短命令初始化，HS 用于视频运行期间上传 LUT。主机保存多个原始 MI 文件，选择后上传到 FPGA 原有的一份 4096×8 LUT RAM；设置实际播放帧数 1～64。波形不写入 Flash，重新配置 FPGA/断电后恢复位流内默认波形。

## 协议

控制使用 Generic Short Write（DT `23`），数据使用 Generic Long Write（DT `29`）：

| 数据类型 | 负载 | 含义 |
|---|---|---|
| `23` | `60 A6` | BEGIN：LUT 失效、立即钳位面板输出，并请求 PMIC 待机；写地址归零 |
| `23` | `61 NN` | 设置待用的实际帧数，十六进制 `01..40`，即 1～64；LUT 此时仍无效 |
| `29` | `D0 D0 D0 D0 D1 D1 D1 D1 ...` | 将每个 MI 字节连续发送四份，按 MI 地址顺序上传 |
| `23` | `63 00` | COMMIT：完整收到 4096 个 MI 字节、设置过合法帧数、接收过程未报告错误后才恢复 LUT 有效 |
| `23` | `63 0C` | COMMIT 并选择 AUTO LUT，校验条件和 `63 00` 相同 |
| `23` | `60 00` | ABORT：取消本次上传，LUT 保持无效，必须重新完整上传 |
| `23` | `50 0C` | 选择 AUTO LUT，含义与之前一致 |
| `23` | `50 0E` | 选择 Pure LUT，直接按上一完成灰阶到目标灰阶的 LUT 波形刷新 |

Pure LUT 使用全屏统一的相位。在一帧内逐像素采集 4 位灰阶目标，下一帧从相位 0 开始播放。源和目标在整轮 1～64 帧内锁定，末相位采集下一轮目标；灰阶未变的像素不驱动。模式切换或上电仍执行初始化清屏。播放过程中必须持续提供 DSI 视频和时钟，并等波形完成后再发送会引起 HS 重训、待机或 LUT 上传的命令。这些操作可以复位显示链路或立即钳位输出。

已经处于 Pure LUT 时，用 `63 00` 提交可保留当前模式。上传到其他模式后再用 `50 0E` 选择 Pure LUT。`63 0C` 仍选择 AUTO LUT。

**旧的 `60 A5` / 4096 次 `62 DD` / XOR 提交协议已经停止使用，必须重新生成上传文件。** 不能向新版本发送之前的逐字节 DTS。`63 00` 的 `00` 是固定提交值，不是 XOR。

HS LUT 长包负载必须非空且长度是 4 的倍数。HS 与 LP 均校验 payload CRC16，并保留头部 ECC 校验；DSI Host 自动生成 CRC16，主机工具不能把 CRC 作为负载追加。自动训练按包头 ECC、包完成事件和负载 CRC 判断采样 tap 是否可用；负载位错误的 tap 不会通过训练。运行期 CRC 结果不阻塞像素流水线。

MI 文件本身仍是 4096 字节，只有发送时才展开成 16384 字节。四份编码让每个接收时钟最多解出一个 MI 字节，直接写原有的 8 位 SDPB；处理一字节、两字节、三字节或整字起始偏移时不需要高速跨时钟 FIFO或 32 位移位拼接器。原有两块波形 BSRAM 及其官方 IPC 均保持 4096×8。生成器和 C 工具在发送前检查每组四份一致。

默认每个长包承载 **16 个 MI 字节 / 64 个线上负载字节**，4096 字节需要 256 个长包；加 BEGIN、帧数和 COMMIT，共 **259 个包**。可用 `--chunk-bytes 1..16` 调小每包 MI 字节数。工具将线上负载限制为 64 字节，以限制一次排入主机 payload FIFO 的数据量。

少数据、多数据、ECC 错误、非法包长、未设置帧数、帧数越界、旧 `62` 数据命令或非法提交都不能恢复 LUT 有效。错误会终止当前上传；后续数据和提交被忽略，必须重新 BEGIN。数据先写入已经失效的单份 RAM，不能回滚。COMMIT 前不得恢复面板驱动。

BEGIN 后等待 50 ms 再开始数据传送，COMMIT 后等待 50 ms。成功提交后，若原来的面板电源请求是开启，会重新上电并执行原有 32 帧清屏；如果此前发送 `51 00`，则仍保持关机，直到 `51 01`。默认 `63 00` 保持当前显示模式，`--select-autolut` 将最后一包改为 `63 0C`。这版固件应重新生成带自动模式选择的旧上传文件，以免旧文件在提交后再发出单独的模式命令。FPGA 以成功提交为重训请求，等待当前 HS burst 结束后启动。

HS LUT 命令、数据及 RAM 写口共用接收 word clock。有效状态通过同步器送到系统时钟域驱动 PMIC；原始无效状态同时用于立即钳位面板引脚，保护不依赖像素时钟。帧数只在停止驱动期间改变，再同步到像素域。

**LUT 上传仅支持双 Lane 的 HS 路径，需要持续运行的视频/时钟。** LPDT 开机模式、面板电源和清屏命令仍保留，但LPDT LUT 上传不再支持。通用 LP 长包事件接口为 `event_type=4` 开始（`long_length` 为 16 位负载长度）、`5` 原始字节、`6` 结束（`event_data[0]` 为 CRC 结果）、`2` 接收错误；数据在 CRC 结果前到达，消费者必须等待结束结果。该接口不要求四字节重复，当前在 `vin_mipi` 留空，因此综合可能裁剪未使用的长包逻辑；它不是一个已接入功能后端的 LP 命令。保持 DSI Host 在 Video Mode，禁止为上传切换 `MODE_CFG`。

## 生成上传文件

仓库根目录，例如 30 帧的 gray8 GC16：

```powershell
python Firmware/V2/scripts/transport/lut_upload.py Firmware/V2/scripts/waveforms/E0470A01/MindReset/raw/gray8_gc16.mi --frames 30 --select-autolut -o tmp/gray8_gc16-long.dts
python Firmware/V2/scripts/transport/lut_upload.py Firmware/V2/scripts/waveforms/E0470A01/MindReset/raw/gray8_gc16.mi --frames 30 --select-autolut --format binary -o tmp/gray8_gc16-long.bin
```

生成器严格检查 MI 的 Hex/4096/8 头和数据长度。帧数必须明确指定，不能通过尾部零值推断；零驱动阶段也是合法波形的一部分。

DTS/二进制记录格式均为 `[DT, 发送后延时ms, 负载长度, 负载...]`，长度随包而变，适配仓库现有 `panel-init-sequence` 封装。二进制文件不是裸 DSI 线流。记录示例：

```text
23 32 02 60 A6                 # BEGIN，随后等 50 ms
23 00 02 61 1E                 # 30 帧
29 01 40 ...64 个展开数据字节... # 长包，随后等 1 ms
...
23 32 02 63 00                 # COMMIT，随后等 50 ms
                                # 使用 63 0C 替代 63 00 可同时选择 AUTO LUT
```

默认 DTS 指定延时合计 0.356 秒。C 工具目前保守地保证每包至少 1 ms 间隔，即使生成时设置了零延时也如此。实际还包括主机发送、FIFO 等待和工具恢复配置前的等待；面板重新清屏、预驱动、holdoff 及等待全局阶段对齐另外计时，不能把上传时间当作整次刷新时间。

## RK3506 实时发送

先烧录支持当前协议的新位流。旧固件不会识别这一上传协议。

将 `dsi_lut_upload.c` 和生成的 `.bin` 复制到 Linux 系统，保持原来的视频运行，在该系统编译、检查并发送：

```sh
cc -O2 -std=c11 -Wall -Wextra -o ~/dsi_lut_upload ~/dsi_lut_upload.c
~/dsi_lut_upload --dry-run ~/gray8_gc16-long.bin
~/dsi_lut_upload ~/gray8_gc16-long.bin
```

若只有 DTS，可用更新的 Python 脚本转换；此步骤不访问 DSI：

```sh
python3 ~/send_lut_dts.py ~/gray8_gc16-long.dts --write-binary ~/gray8_gc16-long.bin
```

**原来的 `dsi_cmd --hs 寄存器 值` 只会发送短包，不能用于这里的长包上传。** 新 C 工具向 `GEN_PLD_DATA` 写入每包的 64 个负载字节，再向 `GEN_HDR` 写入 DT=29 和 Word Count，由 Host 添加 ECC/CRC16。

C 工具只映射/设置一次：整个会话清除 `CMD_MODE_CFG[10/14]` 和 `VID_MODE_CFG[15]`，结束后恢复一次。不会在包与包之间反复恢复配置，也不会写 `MODE_CFG`、PHY、时钟或视频时序寄存器。它检查 FIFO 超时，打印 Before/Session HS/After；发生错误时停止。若发送包头前 payload FIFO 已有未提交数据，会要求重启 DSI Host 后再尝试，不能直接在残留负载后接着重传。

可用 `~/dsi_lut_upload --probe 4096` 单独发送 4096 条被 FPGA 忽略的 `7F 00` 短命令，比较大量命令插入是否导致偏移，不更改 LUT 或面板电源。

旧工具每条命令反复切换 `VID=bf02/3f02` 和 `CMD=0400/0000` 的行为已由板上日志确认，单独 `51 00/01` 没有复现偏移。但这仍未证明偏移根因。长包方案和新工具减少了命令与配置切换次数，**是否解决板上偏移还需要实测**。FPGA 没有提交状态读回，C 工具退出成功只表示主机发送流程完成。

## 上电默认波形与帧数

工程使用 `src/gowin_sdpb/gowin_sdpb_lut16.ipc`，初始化文件目前是 `waveform/gc16.mi`（48 帧）。保留官方生成的 A/B 均 4096×8、Bypass、同步复位配置。修改上电默认 MI 后，须重新生成该 IP 并综合；仅替换 MI 不会修改已生成的 Verilog INIT_RAM。旧 pROM 已从工程禁用。

`LUT_FRAMES` 表示实际上电阶段数 1～64；运行时 `61 NN` 覆盖它，内部按 `N-1` 倒计时，读取阶段 `0..N-1`。旧实现宏值 48 会走 49 个阶段，现在 48 明确表示 48 帧。仍使用等长扫描帧，没有引入 `phase_times`。

原始 MI 字节地址为 `(phase << 6) | (target << 2) | (source >> 2)`，字节内驱动字段位移为 `2 * (source & 3)`，本次未改变。

## 验证与资源

运行 `python Firmware/V2/scripts/tests/test_pure_lut.py` 可验证 Auto LUT 的同半区免预刷、全屏静止后放行，以及 Auto LUT 和 Pure LUT 的相位边界。GW1NSR-4C 双 Lane 位流使用 Gowin V1.9.12，打开工程后用 `set_option -place_option 0 -route_option 1` 再执行 `run all`。该布局布线选项下已验证 Setup 和 Hold TNS 均为 0。

```powershell
python Firmware/V2/scripts/tests/test_lut_upload.py
python Firmware/V2/scripts/tests/run_lut_tests.py
```

集成仿真需要 ModelSim 和 Gowin `prim_sim.v`，可用 `--vsim`、`--prim-sim` 指定路径。覆盖上电 MI 全部 16384 个驱动项、上传后读回、四种长包头偏移、最小数据块/整份大包、与 RGB 包交错、CRC/ECC 错误、截断/超长/非法长度、取消重传、32 帧清屏以及 1/15/39/48/64 帧的实际计数和结束边界。

为容纳功能，按范围缩小了 PMIC 状态计数器和扫描/清屏计数器，并对实际输入为 Y4<<4 的蓝噪声阈值作了等价化简。蓝噪声保留旧的两个输出路径及延迟（包括原 4b 路径的零扩展行为），通过 4096 个噪声 ROM 位置×16 种 Y4 输入的对照测试；未使用的噪声 ROM 半部因此被综合裁剪，总 BSRAM 省一块。两个 PMIC 配置分别通过 400 万周期的对照，包含关开机、复位、NACK 重试。PHY 与自动训练没有修改。

2026-10-24，Gowin V1.9.12，默认 GW1NSR-4C 双 Lane 配置完成综合、布局布线和位流生成：

| 资源 | 上一版短包上传 | 当前 0x29 上传 |
|---|---:|---:|
| Logic | 4585/4608 | 4586/4608 |
| Register | 2624/3612 | 2573/3612 |
| CLS | 2304/2304 | 2304/2304 |
| BSRAM | 10/10 | 9/10 |

当前约束下 Setup/Hold TNS 均为 0；sys/byte/pixel/HyperRAM fabric 的 Fmax 分别为 36.085/65.419/81.928/83.719 MHz，约束为 27/60.096/80/83.001 MHz。原有 PLL 输入频率标签及 `sys_clk_d` 通用时钟布线警告仍在。CLS 已满，其他配置须单独验证。

旧版主机工具曾通过模拟寄存器测试：260 个头部、4096 个 payload FIFO 字写入顺序、会话级两次 CMD/两次 VID 配置写入，以及非法文件在 MMIO 前拒绝。尚未在 RK3506 上编译/运行该版本，长包链路、面板显示效果和偏移问题仍需上板验证。
