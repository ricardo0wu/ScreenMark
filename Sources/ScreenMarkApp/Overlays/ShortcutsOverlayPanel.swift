import AppKit
import ScreenMarkCore
import SwiftUI

@MainActor
public final class ShortcutsOverlayPanel: NSPanel {
    public init(controller: AppController) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 620),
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
                let w: CGFloat = 820
                let h: CGFloat = 620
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

    private var workflowSteps: [(String, String, String)] {
        [
            (L10n.string("shortcuts.workflow.step1.title"), L10n.string("shortcuts.workflow.step1.keys"), L10n.string("shortcuts.workflow.step1.desc")),
            (L10n.string("shortcuts.workflow.step2.title"), L10n.string("shortcuts.workflow.step2.keys"), L10n.string("shortcuts.workflow.step2.desc")),
            (L10n.string("shortcuts.workflow.step3.title"), L10n.string("shortcuts.workflow.step3.keys"), L10n.string("shortcuts.workflow.step3.desc")),
            (L10n.string("shortcuts.workflow.step4.title"), L10n.string("shortcuts.workflow.step4.keys"), L10n.string("shortcuts.workflow.step4.desc"))
        ]
    }

    private var annotationRows: [(String, String)] {
        [
            (L10n.string("shortcuts.row.select.keys"), L10n.string("shortcuts.row.select.desc")),
            ("F / H / L / A", L10n.string("shortcuts.row.draw_tools.desc")),
            ("R / C / M / T / E", L10n.string("shortcuts.row.shape_tools.desc")),
            (L10n.string("shortcuts.row.text_edit.keys"), L10n.string("shortcuts.row.text_edit.desc")),
            (L10n.string("shortcuts.row.delete_selected.keys"), L10n.string("shortcuts.row.delete_selected.desc")),
            (L10n.string("shortcuts.row.modifiers_shape.keys"), L10n.string("shortcuts.row.modifiers_shape.desc")),
            (L10n.string("shortcuts.row.modifier_control.keys"), L10n.string("shortcuts.row.modifier_control.desc")),
            (L10n.string("shortcuts.row.marquee_delete.keys"), L10n.string("shortcuts.row.marquee_delete.desc")),
            ("1 – 5 / 6", L10n.string("shortcuts.row.colors.desc")),
            (L10n.string("shortcuts.row.screenshots.keys"), L10n.string("shortcuts.row.screenshots.desc")),
            (L10n.string("shortcuts.row.pass_through.keys"), L10n.string("shortcuts.row.pass_through.desc")),
            ("⌘Z / ⌘⇧Z / ⌫", L10n.string("shortcuts.row.history.desc"))
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(L10n.string("shortcuts.title"), systemImage: "book.pages")
                    .font(.headline)
                Spacer()
                Button(L10n.string("shortcuts.close")) {
                    controller.toggleShortcutsCheatsheet()
                }
                .keyboardShortcut(.escape, modifiers: [])
            }

            // Dedicated Workflow Help Section
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(Color(nsColor: .systemCyan))
                    Text(L10n.string("shortcuts.workflow_header"))
                        .font(.subheadline.weight(.semibold))
                }

                VStack(alignment: .leading, spacing: 6) {
                    ForEach(workflowSteps, id: \.0) { step in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(step.0)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(Color(nsColor: .systemCyan))
                                .frame(width: 84, alignment: .leading)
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
                    Text(L10n.string("shortcuts.global_section"))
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
                    Text(L10n.string("shortcuts.annotation_section"))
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
