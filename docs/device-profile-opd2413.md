# 真机档案：一加 Pad 2 Pro (OPD2413)

来源：2026-12-17 用户 root 导出（getevent -lp / dumpsys display / dumpsys input）。

- SoC SM8750P (sun)，Adreno 830，RAM 12GB，存储 256GB（/data 可用约 142GB）
- Android 17 / SDK 37，内核 6.6.118，KernelSU root
- 屏幕 3392x2400（横屏逻辑），density 420dpi (2.625)，物理约 315dpi
- 刷新率档位 30/36/40/45/48/50/60/72/90/120/144Hz；导出时 renderFrameRate=60，
  App 需主动请求高刷（preferredDisplayMode / frameRate 投票）才能吃到 120/144
- `ro.oplus.vrr.pencil.support=1`，`persist.performance.rapid.refresh_rate.level=144`
- `sys.input.resample.latency=5`（输入重采样延迟 5ms 量级）

## 手写笔 touchpanel_pen (/dev/input/event6，独立于手指 touchpanel/event4)

- ABS_X 0..23999，ABS_Y 0..33919（10 倍像素坐标）
- ABS_PRESSURE 0..16383（16384 级压感）
- ABS_TILT_X / ABS_TILT_Y -60°..60°
- ABS_DISTANCE 0..1（悬停只有二值，无高度）
- BTN_STYLUS / BTN_STYLUS2 两个笔身按键，BTN_TOUCH，BTN_DIGI
- dumpsys input: source=TOUCHSCREEN|STYLUS，PRESSURE 归一化 0..1，
  TILT 0..1.571rad，ORIENTATION ±π，DISTANCE 0..1
- 手指触控 10 点 (ABS_MT_SLOT 0..9)，与笔分设备 → 防误触可按 tool type 区分

## 静态信息拿不到、spike 里测的

- 笔采样率 Hz（事件时间戳中位数估算）
- 事件到上屏延迟、Flutter 帧时 worst
- 高刷请求是否生效（fps meter 显示 display.refreshRate）
