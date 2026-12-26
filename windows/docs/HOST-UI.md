# Windows host UI / 主程序界面

| macOS behavior | Windows behavior / Windows 实现 |
|---|---|
| Persistent floating toolbar | 常驻透明圆角条，拖动与物理像素位置保存；托盘/可自定义热键显示隐藏。Persistent translucent toolbar, physical-pixel placement, tray/hotkey recovery. |
| Presentation entry and active state | 绘制、高亮、激光、聚光、放大、白板、按键、指南；状态高亮。Drawing, pointer effects, whiteboard, guide and keystrokes with active indicators. |
| Size, controls and passthrough | Studio 的 sizeUp/sizeDown/toggleControls/togglePassthrough；默认局部 Ctrl+加减、Ctrl+F10、Ctrl+F11。Host does not register these local bindings globally. Custom host bindings require Ctrl+Alt or Ctrl+Shift to prevent double handling. |
| Held passthrough | Studio 使用 Shift 按住临时穿透，松开或失焦恢复；锁定状态独立。Shift temporary passthrough, release/focus-loss restore and independent locked state. |
| Capture safety | 截图租约隐藏工具条并 DwmFlush；录制选区和全录制生命周期隐藏；WDA_EXCLUDEFROMCAPTURE。Hide leases cover capture and recording, with native display affinity and explicit fallback hiding. |
| Clothesline | 曲线直接连接木夹，紧凑比例卡片、类型/时间而非 UUID、矢量图标/本地化提示、全分辨率悬停源图；排序、拖出、回收保护保留。Connected rope/clips, proportionate cards, type/time labels, vector icons and full-source hover preview. |
| Preferences | 工具条显示、截图自动 PNG、截图直入编辑、截图/录屏目录、录制文件复制、启动项、动作热键与语言。Toolbar visibility, automatic PNG, editor entry, output folders, recording clipboard, login, shortcuts and language. |
| Language | 所有主程序控件只显示当前选择语言；语言偏好明确标为重启生效，避免关闭未保存文档。Single-language host surfaces; restart applies language safely without discarding documents. |
| History | Mac 没有独立历史窗口；沿用持久化晾衣架。No independent history window was added. |

Source audit includes FloatingToolbarPanel, ClotheslinePanel, AppSettings and MenuBarController. Studio owns internal presentation state and preferences. The host never mirrors hidden-tool or passthrough state as an unreliable separate toggle; its actions invoke the real controller, and Studio supplies recovery controls. New toolbar icons use WPF vector geometry, avoiding font-dependent missing glyphs.

A new floating toolbar starts centered near the bottom of the work area. Explicit legacy coordinates are preserved. If they overlap the visible desktop drawing tools, the toolbar temporarily moves out of the way. Closing drawing restores the saved position unless the user has dragged the toolbar during drawing.

普通启动的外部鼠标键盘操作、主包自检和 Studio STA 结果分别记录。主包自检只渲染自有窗口，Studio STA 使用受控输入，均不能代替实点。具体复验范围及待验项见对应提交的交付报告。

The host self-test renders owned visuals. Studio STA tests use controlled input. Physical interactions and their evidence are reported separately for each archive. The recording stop and region-movement fixes are included from revision 60db27e onward.
