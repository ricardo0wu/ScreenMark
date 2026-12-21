import AppKit
import AVFoundation
import Foundation
import ScreenMarkAppKit

@MainActor
private func runRecordingSelfCheckIfRequested() -> Bool {
    guard let idx = CommandLine.arguments.firstIndex(of: "--self-check-recording"),
          CommandLine.arguments.indices.contains(idx + 1) else {
        return false
    }
    let outputPath = CommandLine.arguments[idx + 1]
    let outputURL = URL(fileURLWithPath: outputPath)

    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)

    let sem = DispatchSemaphore(value: 0)
    var exitCode: Int32 = 1

    Task { @MainActor in
        defer { sem.signal() }
        do {
            let summary = try await RecordingSelfCheck.run(outputURL: outputURL)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(summary)
            if let json = String(data: data, encoding: .utf8) {
                print(json)
            }
            exitCode = 0
        } catch {
            fputs("Recording self-check failed: \(error.localizedDescription)\n", stderr)
            exitCode = 1
        }
    }

    while sem.wait(timeout: .now()) == .timedOut {
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
    }

    exit(exitCode)
}

@MainActor
func bootstrapScreenMark() {
    if runRecordingSelfCheckIfRequested() {
        return
    }

    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) {
        app.run()
    }
}

bootstrapScreenMark()