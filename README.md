# ClipNote

跨平台学习笔记工具：读 PDF、摘录成脑图、手写批注、间隔复习。Flutter UI + Rust core + PDFium (pdfrx)。
Android 先行，目标 Android / iPadOS / Windows / macOS / Linux。

当前阶段：三个技术 spike，验证通过才正式立项开发。

## Spike 清单与验收

1. **PDF 摘录**：中文 PDF 长按/拖动选字，底部面板显示摘录文本、页段、字符区间与
   PDF 坐标 bounds；跨页选择；大文件（500+ 页）滚动帧率（右上角 fps/worst）。
2. **手写**：笔写字看跟手与压感曲线；面板显示 kind/压感 min-max/倾斜/方位/按键/
   采样率估算；手掌压屏不应产生笔画（防误触）。
3. **脑图 5000**：1000/5000/10000 节点切换，双指缩放拖动或「自动平移测帧率」，
   看 fps 与 worst 帧时、可见节点数（视口裁剪 + LOD 文字）。

## 真机

一加 Pad 2 Pro (OPD2413) 参数见 `docs/device-profile-opd2413.md`。

## 构建

GitHub Actions 单 workflow：cargo test + flutter analyze/test + arm64 debug APK。
本地：`flutter run`（需 Android 设备）；Rust core：`cargo test --manifest-path rust/clipnote_core/Cargo.toml`。

## 路线

- MVP：书架/PDF 导入、阅读摘录高亮、脑图（摘录成节点/拖拽/折叠/自动布局）、
  手写（压感/橡皮/套索）、FSRS 复习卡、导出 PNG/PDF/Markdown/OPML/Anki
- 数据导入/导出：开放格式优先（Markdown/OPML/Anki），私有格式只做单向导入
- 后置：EPUB、OCR、AI、云同步、插件
