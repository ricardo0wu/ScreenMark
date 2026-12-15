import AppKit
import ScreenMarkCore
import SwiftUI

@MainActor
public final class ShortcutsOverlayPanel: NSPanel {
    public init(controller: AppController) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 460),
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
                let w: CGFloat = 700
                let h: CGFloat = 460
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

    private let annotationRows: [(String, String)] = [
        ("V · 按住空格", "选择并拖拽移动任意文字或图形"),
        ("F / H / L / A", "自由画笔 / 荧光笔 / 直线 / 箭头"),
        ("R / C / T / E", "矩形 / 圆形 / 文字 / 橡皮擦"),
        ("点击 / 拖拽文字", "单击改字 · 拖拽移动 · 方向键微调"),
        ("按住 Shift", "画水平/45°直线 或 锁定正方/正圆"),
        ("按住 Option", "绘制半透明填充矩形/圆形"),
        ("按住 Control", "临时反转当前笔画的自动擦除"),
        ("⌘ 点击 / 框选", "精准删除单个或多个标注"),
        ("1 – 5 / 6", "切换常用色 1–5 / 随机渐变色"),
        ("W  ·  按住 Fn", "切换白板画布 · 临时穿透底层应用"),
        ("S / X（⌘S）", "全屏复制截图 / 框选截图原位悬浮并复制"),
        ("⌘Z / ⌘⇧Z / ⌫", "撤销 / 重做 / 删除选中或清空画布"),
        ("[ / ] · / 或 Esc", "调线条粗细 · 快捷键速查 / 退出")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("ScreenMark 快捷键速查", systemImage: "keyboard")
                    .font(.headline)
                Spacer()
                Button("关闭") {
                    controller.toggleShortcutsCheatsheet()
                }
                .keyboardShortcut(.escape, modifiers: [])
            }

            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("全局快捷键")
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

                VStack(alignment: .leading, spacing: 7) {
                    Text("标注模式快捷键")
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
                                .font(.system(size: 12))
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                    }
                }
                .frame(minWidth: 360, maxWidth: .infinity)
            }
        }
        .padding(20)
        .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
        )
    }
}
