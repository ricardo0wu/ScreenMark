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
        ("F / H / L / A", "Freehand / Highlighter / Line / Arrow"),
        ("R / C / T / E", "Rectangle / Circle / Text / Eraser"),
        ("Shift (hold)", "Straight line or 1:1 square/circle"),
        ("Option (hold)", "Semi-transparent filled shape"),
        ("Control (hold)", "Invert Auto-Erase for current stroke"),
        ("⌘ Click / Drag", "Select & delete individual annotations"),
        ("1 – 5 / 6", "Favorite colors 1–5 / Random Gradient"),
        ("W", "Toggle Whiteboard canvas"),
        ("Fn (hold)", "Interactive pass-through to apps"),
        ("⌘Z / ⌘⇧Z / ⌫", "Undo / Redo / Clear all annotations"),
        ("[ / ]", "Decrease / Increase stroke width"),
        ("/ or Esc", "Toggle this cheatsheet / Exit")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("ScreenMark Keyboard Shortcuts", systemImage: "keyboard")
                    .font(.headline)
                Spacer()
                Button("Close") {
                    controller.toggleShortcutsCheatsheet()
                }
                .keyboardShortcut(.escape, modifiers: [])
            }

            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Global Shortcuts")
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
                    Text("While Annotating")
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
