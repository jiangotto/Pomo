# DSI 按需视频传输（Clock Lane 连续 HS）

本协议用于页面静止后停止重复发送 Video Mode 图像，UI 更新时再恢复。首版目标是在不增加
POMO 暂停状态机、不停像素 PLL、不切断 HyperRAM 和面板供电的前提下，消除静止画面的
帧重发。

## 结论与边界

采用 **Video Mode 不变，Clock Lane 连续 HS，Data Lane 在帧间回到 LP11**。

- 不切到 Command Mode，不把 DCS 长写改作逐行图像传输。当前 FPGA 只接收 Video Mode 的
  VSS/HSS 和 RGB888 `DT=0x3E` 长包。
- 不新增 `54` 暂停命令，也不增加 `INIT_PAUSED`。POMO 的加载/清屏状态机保持原样。
- `50/51/52` 的语义不变；`50` 发送与已保留模式相同的值时仍更新寄存器，但不再请求 PHY
  IODELAY 重训。不同模式值、`51` 和 `52` 仍按原逻辑处理。
- **此首版不是整条 DSI 回 LP。** Clock Lane 必须持续输出 HS 时钟。若 Clock Lane 也
  停到 LP，当前像素 PLL 的参考时钟会消失，动态 ODIV 和失锁复位链会触发重新训练、
  视频域复位和 `INIT_CLEARING`。严格停时钟需要独立的时钟保持/切换方案，不在本版范围。

## 线协议和帧边界

Host 保持 Video Mode 的配置和行场时序不变，仅控制何时输出完整帧：

1. 更新期间保持正常 Video Mode，可用连续 HS；每帧必须包含完整尾部 VFP、VSE。
2. 屏幕最后一次内容变化后，继续发送相同的完整帧，直到最坏 EPD 波形已经结束。
3. 在最后一次 VOP/DSI 帧完成后的边界停止发送像素数据；Data Lane 保持 LP11，不再发
   VSS、HSS、RGB 长包或只含同步包的“空帧”。
4. 需要更新时从新的 VSS 开始发送完整帧。Clock Lane 和 DSI 配置始终保持不变。

当前时序为 1216×684、输入 `VBP=20`、85 Hz 级像素率：每行 1376 像素时钟，每帧
`VSYNC 5 + VBP 20 + VACT 684 + VFP 3 = 712` 行。一帧约 11.66 ms。

一次帧只有发完最后一个 VFP 行后，[pomo.v](../../src/pomo.v) 的
`frame_valid/scan_v_cnt` 才会回到空闲；在最后一条有效行就停流、只停 DE 但仍发
VSS/HSS，都会使门极/源极时序停在不完整状态，禁止这样使用。

## FPGA 状态保持和恢复

Data Lane 回 LP 后，每个 Data Lane burst 的 `ready/link_ready` 仍按原设计在 SoT
边界重新获取；这只复位 lane aligner 和协议解析器，不复位 B2P、POMO 或 HyperRAM。
Clock Lane 连续 HS 时，以下状态在静止空档保持不变：

- `mipi_pll_odiv_ctrl`、像素 PLL、`pixel_pll_ready` 和 `receiver_trained`；
- B2P 的跨时钟同步、行队列状态和 `video_frame_ready`；
- POMO 的 `init_state`、`active_mode`、`requested_mode`、`al_framecnt`、像素状态和
  HyperRAM 帧缓存；
- PMIC 请求与面板输出使能。无帧期间 EPD 输出停在现有安全电平：
  `gdclk=0, gdsp=1, sdclk=0, sdle=0, sdce=1`，数据总线保持最后一个值但未被选通。

空闲期间像素时钟仍运行，但 `bi_de/bo_de` 和扫描区域均为 0，HyperRAM DMA 与 EPD
扫描都不再产生新访问。恢复时不重走训练、不清屏：Clock Lane 已保持锁定，POMO 没有
复位；恢复帧的首个 VSS 会重新取得行/场同步，POMO 从完整帧继续原状态。

建议恢复后连续确认至少两个完整帧，再允许下一次暂停。正常情况下第一个完整帧已经有效。
如果中途破坏了帧，例如未发完 VFP 就停流，则不属于本协议支持的安全暂停；下一 VSS 按
既有 B2P 恢复路径处理，不能保证首帧无丢弃。

## 帧数保护和冷启动

FPGA 没有 DSI 反向读回、BTA 或状态 GPIO，Host 不能读取 `v_ready`。首版由 Host 使用
确定性帧数保护；期间不得改变 framebuffer 内容。

| 场景 | 建议连续完整帧数 | 说明 |
|---|---:|---|
| 正常更新后通用保护 | **180 帧（约 2.1 s）** | 覆盖 Auto LUT 运行中的旧波形、快响应、60 帧静默窗和 48 帧 LUT |
| Pure LUT `0E` 且模式已知 | 100 帧 | 任意相位捕获最多约 96 帧 |
| Fast Mono `08/0A` | 16 帧 | 正常过渡约 10 帧，留余量 |
| Fast Grey `0B` | 24 帧 | 覆盖单色驱动、holdoff 和最终灰度阶段 |
| 冷启动或执行 `50` 改模式、`51`、`52` 后 | **163 帧（约 1.9 s）** | 覆盖 PLL/训练、32 帧清屏和后续波形；保守使用 180 帧亦可 |

如果软件能可靠记录当前模式和最后一次内容变化时刻，可按上表缩短保护时间；否则统一使用
180 帧。模式切换或上报内容更新时，保护计数立即重新开始。

## Linux/DRM 最小接口

Linux 侧只需要一个“暂停/恢复 VOP 帧输出”的受控入口，不需要新增 DSI 包：

- **暂停**：在完整帧结束时让旧 VOP 进入 standby（`SYS_CTRL2(0x18).bit1=1`），等待
  `DSP_HOLD_VALID` 中断，随后 Data Lane 应完全空闲。不要调用 panel unprepare、encoder
  disable、DPMS Off、`drm_panel_disable()` 或关闭 `vcc3v3_lcd`。
- **恢复**：RK3506 旧 VOP 不能只清 `standby` 热恢复。已验证的序列是：先持有
  `crtc->mutex` 与 VOP 锁，清 `SYS_CTRL2.bit1=0`，调用 `vop_cfg_done()`，清除残留的
  `DSP_HOLD_VALID/FS_INTR`，并重新使能 `FS_INTR`（等价于 `vop_crtc_enable_vblank()`）。
  恢复后 VOP IRQ 继续按帧递增。不要走完整 DRM atomic disable/enable，不要切换 DSI
  Command Mode，不改行场时序，不重放 `51/52`。
- **DSI 保持**：保持 `DSI_PWR_UP`、`DSI_PHY_RSTZ`、`DSI_MODE_CFG`、
  `DSI_VID_MODE_CFG`、DPI 时序和采样时钟配置不变。DesignWare Host 的
  `DSI_LPCLK_CTRL`（偏移 `0x94`）必须保持 `PHY_TXREQUESTCLKHS=1`，且不要启用
  `AUTO_CLKLANE_CTRL`；设备树不得启用 `MIPI_DSI_CLOCK_NON_CONTINUOUS`。
- **帧输出验收**：VOP standby 生效后必须确认 DSI Data Lane 不再发送任何 VSS/HSS/RGB；
  若只停 DE 而 Host 仍发同步包或空帧，则不合格，应改为停止 DWC 视频包发送但保留
  PHY/Clock Lane。

暂停/恢复本身不发送 `50`。如果 Linux 的恢复流程会重放与当前模式相同的 LP `50 0E`，
POMO 状态层保持幂等；本版也让相同的 HS `50 0E` 不再触发 IODELAY 重训。

## FPGA 侧实现位置

- [mipi_dphy_rx_custom.v](../../src/mipi_dphy_rx_custom.v)：Clock Lane 的 `MIPI_IBUF.HSREN`
  常开，不再跟随 Data Lane 的 `hs_en`。Data Lane 的 `HSREN` 仍只在 HS burst 打开。
- [tcon_regs.v](../../src/tcon_regs.v)：同值 HS `50` 仍写入模式邮箱，但
  `hs_retrain_request` 不请求重训；不同模式、`51`、`52` 保持原行为。
- [test_on_demand_b2p.sv](../tests/test_on_demand_b2p.sv)：验证两帧之间长空闲后的
  vsync、像素顺序、像素数量和 fault 状态。
- [test_pure_lut.sv](../tests/test_pure_lut.sv)：验证无 VSS 空档期间 POMO 的恢复/波形
  状态、相位和 EPD 安全输出保持。

本版节省的是 Data Lane 的图像重发、B2P 活跃数据、HyperRAM DMA 和 EPD 扫描；像素 PLL、
Clock Lane HS 和 HyperRAM 内部时钟仍然运行。进一步降低静态功耗需要另行验证 Clock Lane
停时钟时的像素时钟保持或 HyperRAM 混合休眠。

## 首版构建和回归

基于 `1a31881`，使用 `place_option=0 / route_option=1` 完整构建：

- PnR Logic：`4498/4608 -> 4401/4608`（4021 LUT + 380 ALU）；
- Register：`2450 -> 2460`；CLS `2300/2304 -> 2295/2304`；BSRAM 保持 `9/10`；
- 最差 Setup `+0.004 ns -> +0.031 ns`，最差 Hold `+0.325 ns`，均 0 违例；
- 综合网表确认 `u_clk_ibuf.HSREN` 接 `VCC`，两个 Data Lane 的 `HSREN` 仍接
  `hs_en_reg`；
- 位流 [Pomo.fs](../../impl/pnr/Pomo.fs)，SHA-256
  `6CBC1C2549AA66459B97AF57850C4CC962BB76013B1089446F83D78A79875789`。

回归通过：`test_hs_commands`（同值 HS `50 0E` 不重训、旧上传命令拒绝）、
`test_on_demand_b2p`、`test_pure_lut`、`test_lp_short`、`test_hs_crc`、
`test_mipi_pixel_fifo`、`test_wvfmlut_rom`、`test_fb_state_packer` 及波形编辑器测试。

## 真机联调记录

RK3506 配合 VOP `scan_standby` 入口完成连续 5 次暂停/恢复，VOP IRQ 在暂停期间不增、
恢复后约 82 Hz 递增，无 timeout 或错误。实体屏画面完整，无缺行、偏移；触摸可立即唤醒。
联调期间整机功率表读数约为：待机 `1.32 W`，触摸唤醒后 `1.50 W`。

位流已归档为 `outputs/pomo-firmware/pomo-fpga-dsi-on-demand.fs`；构建目录中的
`Pomo.fs` 不作为 Git 文件提交。
