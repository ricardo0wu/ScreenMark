import AppKit
import ScreenMarkCore
import SwiftUI

@MainActor
public final class ShortcutsOverlayPanel: NSPanel {
    public init(controller: AppController) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 600),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        self.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.isReleasedWhenClosed = false
        self.contentView = NSHostingView(rootView: ShortcutsCheatsheetView(controller: controller))
    }

    public func setVisible(_ visible: Bool, on screen: NSScreen?) {
        if visible {
            if let screen = screen ?? NSScreen.main {
                let w: CGFloat = 760
                let h: CGFloat = 600
                let rect = NSRect(
                    x: screen.visibleFrame.midX - w / 2,
                    y: screen.visibleFrame.midY - h / 2,
                    width: w,
                    height: h
                )
                setFrame(rect, display: true)
            }
            orderFrontRegardless()
        } else if isVisible {
            orderOut(nil)
        }
    }
}

struct ShortcutsCheatsheetView: View {
    @ObservedObject var controller: AppController

    private let workflowSteps: [(String, String, String)] = [
        ("1. 桌面标注", "⌃A", "画箭头、圆框、荧光笔、马赛克(M)或写字；用 V 可拖拽调整线条/文字，点选中框右上角半透明 × 精准删除；按 Esc 可随时在穿透模式与绘制模式间一键切换。"),
        ("2. 框选截图", "X / ⌘S / ⌃⇧X", "拖拽拉框后可继续拖边角精调选区，底部工具条支持画框/箭头/马赛克/文字、OCR 识字、保存 PNG、📌 原位贴图，点 ✓ 或回车/双击直接复制到剪贴板。"),
        ("3. 原位悬浮", "点击工具条 📌", "点击框选工具条上的 📌 即可原位悬浮贴图，同时默认保留当前标注画布；贴图可拖动摆位、滚轮缩放、悬停底部细滑块调透明度、右上角复制（变绿 ✓），支持二次标注再截图。"),
        ("4. 双击关闭", "双击 / Esc · ⌃⇧R", "用完双击贴图即可平滑关闭；手滑误删可随时按 ⌃⇧R 或菜单栏一键恢复最近关闭的 5 张贴图。")
    ]

    private let annotationRows: [(String, String)] = [
        ("V · 按住空格", "选择并拖拽移动任意文字或线条（相邻线优先后画）"),
        ("F / H / L / A", "自由画笔 / 荧光笔 / 直线 / 箭头"),
        ("R / C / M / T / E", "矩形 / 圆形 / 马赛克(Option矩形块) / 文字 / 橡皮擦"),
        ("点击 / 拖拽文字", "单击原地改字 · 拖拽移动 · 方向键微调"),
        ("选中框右上角 ×", "一键删除当前选中的单个图形或文字"),
        ("按住 Shift / Option", "水平/45°直线与正圆正方 · 半透明填充"),
        ("按住 Control", "临时反转当前笔画的自动擦除"),
        ("⌘ 点击 / 框选", "精准删除单个或多个标注"),
        ("1 – 5 / 6", "切换常用色 1–5 / 随机渐变色"),
        ("S / X（⌘S）", "全屏复制截图 / 框选截图原位悬浮并复制"),
        ("Esc · 按住 Fn", "一键切换穿透 / 绘制模式（操作底层页面）· 按住 Fn 临时穿透"),
        ("⌘Z / ⌘⇧Z / ⌫", "撤销 / 重做 / 删除选中或清空画布")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("ScreenMark 使用指南与快捷键速查", systemImage: "book.pages")
                    .font(.headline)
                Spacer()
                Button("关闭") {
                    controller.toggleShortcutsCheatsheet()
                }
                .keyboardShortcut(.escape, modifiers: [])
            }

            // Dedicated Workflow Help Section
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(Color(nsColor: .systemCyan))
                    Text("核心工作流：桌面标注 → 框选截图原位悬浮 → 双击关闭")
                        .font(.subheadline.weight(.semibold))
                }

                VStack(alignment: .leading, spacing: 6) {
                    ForEach(workflowSteps, id: \.0) { step in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(step.0)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(Color(nsColor: .systemCyan))
                                .frame(width: 78, alignment: .leading)
                            Text(step.1)
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                                .fixedSize()
                            Text(step.2)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.primary.opacity(0.92))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(12)
            .background(Color(nsColor: .systemCyan).opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color(nsColor: .systemCyan).opacity(0.28), lineWidth: 1)
            )

            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("全局快捷键（可在偏好设置中自定义）")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(GlobalHotKeyAction.allCases) { action in
                        HStack {
                            Text(action.displayName)
                                .font(.system(size: 12))
                            Spacer()
                            Text(controller.settings.shortcut(for: action).displayString)
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 4))
                        }
                    }
                }
                .frame(maxWidth: .infinity)

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text("画屏标注模式快捷键")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(annotationRows, id: \.0) { row in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(row.0)
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 4))
                                .fixedSize()
                            Text(row.1)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                    }
                }
                .frame(minWidth: 380, maxWidth: .infinity)
            }
        }
        .padding(18)
        .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
        )
    }
}
