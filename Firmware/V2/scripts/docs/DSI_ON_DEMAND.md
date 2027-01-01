# DSI 按需视频传输（Clock Lane 连续 HS）

本协议用于页面静止后停止重复发送 Video Mode 图像，UI 更新时再恢复。目标是在不增加
POMO 暂停状态机、不停像素 PLL、不切断 HyperRAM 和面板供电的前提下，消除静止画面的
帧重发。

## 结论与边界

采用 **Video Mode 不变，Clock Lane 连续 HS，Data Lane 在帧间回到 LP11**。

- 不切到 Command Mode，不把 DCS 长写改作逐行图像传输。当前 FPGA 只接收 Video Mode 的
  VSS/HSS 和 RGB888 `DT=0x3E` 长包。
- 不新增 `54` 暂停命令，也不增加 `INIT_PAUSED`。POMO 的加载/清屏状态机保持原样。
- `50/51/52` 的语义不变；`50` 发送与已保留模式相同的值时仍更新寄存器，但不再请求 PHY
  IODELAY 重训。`51 00` 保留接收时钟以完成[关屏锁存](EPD_GATE.md)。不同模式值、`51 01` 和 `52` 仍会重训。
- **仅数据通道回到 LP。** Clock Lane 必须持续输出 HS 时钟。若 Clock Lane 也
  停到 LP，当前像素 PLL 的参考时钟会消失，动态 ODIV 和失锁复位链会触发重新训练、
  视频域复位和 `INIT_CLEARING`。严格停时钟需要独立的时钟保持/切换方案，不在本版范围。

## 线协议和帧边界

Host 保持 Video Mode 的配置和行场时序不变，仅控制何时输出完整帧：

1. 更新期间保持正常 Video Mode，可用连续 HS；每帧必须包含完整尾部 VFP、VSE。
2. 屏幕最后一次内容变化后，继续发送相同的完整帧，在帧间通过 LP 读取已完成帧的状态。
3. 在最后一次 VOP/DSI 帧完成后的边界停止发送像素数据；Data Lane 保持 LP11，不再发
   VSS、HSS、RGB 长包或只含同步包的“空帧”。
4. 需要更新时从新的 VSS 开始发送完整帧。Clock Lane 和 DSI 配置始终保持不变。

默认面板示例为 1216×684、输入 `VBP=20`、85 Hz 级像素率：每行 1376 像素时钟，每帧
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

## 通过 LP 回读已完成帧

在 Video Mode、连续 HS 时钟、正常扫描期间，主机通过 VC0 先设最大回包长度为 2
（DT 37），再发 DCS Read（DT 06，数据 53 00），允许 BTA。两个短包可以共用一次
Escape，也可以分开。FPGA 校验头部 ECC，在读请求到来时锁存最近一次完成帧的状态。
Lane 0 依次发送 LPDT 入口字节 87、DT 22、标志、8 位帧号和 ECC。这里的 53 是
Pomo 的协议扩展，使用前须确认两端固件匹配。

| 标志 | 含义 | 主机处理 |
|---|---|---|
| A9 | 正常模式，完整画面且波形已结束 | 仅在确认帧号前进后允许停扫 |
| 21 | 正在刷新 | 保持扫描 |
| 其他、超时或错包 | 启动、切换、帧异常或读取失败 | 丢弃参考帧，保持扫描 |

帧号按模 256 递增，异常帧也占用序号。开始绘制时先恢复扫描并清除参考帧，最后一次
提交后再建立新参考。取正常回包的帧号为参考，后续必须读到 A9，且相对参考的无符号
8 位差值处于 2 至 127。停扫前再次确认没有新绘制请求。定时器只安排检查，不授权停扫。
无法观测写入的前台程序保持连续扫描。

换屏时调整 [defines.vh](../../src/defines.vh) 的输入时序。每行 RGB888 负载按
DEFAULT_HACT × 3 校验。有效像素计数和计数器位宽由 EPD_HACT × EPD_VACT 推导，
包括启用像素重排时。每行需一个完整 RGB888 包。默认精简 CRC 路径支持偶数字节
位置的包头，若主机允许奇数偏移，将 MIPI_RX_EVEN_HEADERS 设为 0 后重新核算资源。
解析器的 RGB_LINE_BYTES=0 保留通用变长包校验。双通道配置、物理总线宽度、源极对齐、
内存带宽、面板电压、时序、波形与 LP 输出电气裕量仍须按板核定。

## Linux/DRM 最小接口

主机需要帧间 LP 状态读取和受控的 VOP 暂停/恢复入口。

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
  `hs_retrain_request` 不请求重训；`51 00` 也不请求重训。不同模式、`51 01`、`52` 保持原行为。
- [test_on_demand_b2p.sv](../tests/test_on_demand_b2p.sv)：验证两帧之间长空闲后的
  vsync、像素顺序、像素数量和 fault 状态。
- [test_pure_lut.sv](../tests/test_pure_lut.sv)：验证无 VSS 空档期间 POMO 的恢复/波形
  状态、相位和 EPD 安全输出保持。

本版节省的是 Data Lane 的图像重发、B2P 活跃数据、HyperRAM DMA 和 EPD 扫描；像素 PLL、
Clock Lane HS 和 HyperRAM 内部时钟仍然运行。进一步降低静态功耗需要另行验证 Clock Lane
停时钟时的像素时钟保持或 HyperRAM 混合休眠。

## 构建与复核

正式工程 [Pomo.gprj](../../Pomo.gprj) 直接包含帧状态跨时钟同步和 LP 回读模块。可以在 Gowin EDA 中打开工程，也可以在仓库根目录使用 Python 3 和 Gowin 1.9.12 build 82029 构建副本。每次使用新目录，避免混用旧布局。

```powershell
python Firmware/V2/scripts/build/stage_dcs.py tmp/dcs53-new
if ($LASTEXITCODE) { throw "Failed to stage the V2 project" }
Push-Location tmp/dcs53-new
try {
    & 'D:/Gowin/Gowin_V1.9.12_x64/IDE/bin/gw_sh.exe' build.tcl
    if ($LASTEXITCODE) { throw "Gowin build failed" }
} finally {
    Pop-Location
}
```

构建产物为 `tmp/dcs53-new/impl/pnr/Pomo.fs`。加入 CKV 保护之前的 1216×684 参考构建使用
4480/4608 Logic 和 9/10 BSRAM，原始输出的 User Code 为 `8E2D`。请核对
CK3000 和 TA1123 提示的 PLL 标称时钟及实际时钟约束。

加入 CKV 保护和中性锁存后，当前参考构建的原始输出为 `29F8`，使用 4582/4608 Logic 和 9/10 BSRAM。增强版 `76AD` 已在该开发板的 SRAM 和内置 Flash 上验证回读。此布局最差 setup 余量为 0.010 ns、hold 余量为 0.413 ns。更改工程或工具版本后需重新检查时序。

**开发板 LP 回读**　完整构建会核对本轮引脚报告、时序、位流格式和 Lane 0 局部配置，符合条件后自动计算新的 UserCode，生成 `impl/pnr/Pomo-LP.fs`。请确认 `impl/Pomo-LP.log` 显示 `Ready`。只重跑布局布线时应重新生成增强版。具体操作和硬件限制见[开发板说明](../../experiments/dae2/README.md)。主机读取失败时保持扫描。

另两组离线构建使用共享的四级移位选择器，映射为 Gowin LUT3，保留原有流水线。

```powershell
python Firmware/V2/scripts/build/stage_dcs.py tmp/test800 --size 800 600 --explicit-mux
python Firmware/V2/scripts/build/stage_dcs.py tmp/test1024 --size 1024 768 --explicit-mux --place 1
```

进入相应目录只运行 gw_sh.exe build.tcl。两组配置在参考时钟约束下均无 setup/hold 违例。
1024×768 使用默认布局 0 时有 4 个 setup 违例。参数只替换有效区域，不能据此直接上屏。
重新核对板级参数和完整时序报告，再验证实物。未通过引脚和局部配置检查的布局不得强行套用驱动调整。

回归命令见[构建和回读测试](../README.md#构建和回读测试)。test_hs_crc.py 核对变长包、行宽、对齐和坏包。
test_dcs_status.py
核对请求、快照、序号、回包和方向交接。test_on_demand_b2p.py 核对长空闲后的像素流。
