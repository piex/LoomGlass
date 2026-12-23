// macOS 15+. Compile with swiftc -parse-as-library scripts/record-window.swift -o .build/record-window
import AppKit
import AVFoundation
import ScreenCaptureKit

final class Monitor: NSObject, SCRecordingOutputDelegate {
    private let completion = DispatchSemaphore(value: 0)

    func recordingOutputDidStartRecording(_ output: SCRecordingOutput) {
        FileHandle.standardOutput.write(Data("READY\n".utf8))
    }

    func recordingOutputDidFinishRecording(_ output: SCRecordingOutput) {
        completion.signal()
    }

    func recordingOutput(_ output: SCRecordingOutput, didFailWithError error: Error) {
        // The parent reads stdout only up to READY. Preserve failures that
        // the writer reports asynchronously after capture has started.
        FileHandle.standardError.write(Data("Recording failed \(error)\n".utf8))
        exit(2)
    }

    func waitForFinish() async throws {
        let signal = completion
        let finished = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: signal.wait(timeout: .now() + 10) == .success)
            }
        }
        if !finished { throw CocoaError(.fileWriteUnknown) }
    }
}

@main struct Capture {
    static func main() async throws {
        let args = CommandLine.arguments
        guard args.count == 4, let duration = Double(args[3]), duration > 0, duration <= 3600 else {
            print("Usage: record-window <window ID or exact title> <new.mp4> <seconds, up to 3600>")
            exit(1)
        }
        guard !FileManager.default.fileExists(atPath: args[2]) else {
            print("Output file already exists")
            exit(1)
        }
        _ = NSApplication.shared
        // ScreenCaptureKit may still list the preceding tab's title. Start
        // the run clock only after the exact target window becomes visible.
        var matches: [SCWindow] = []
        for attempt in 0...12 {
            if attempt != 0 { try await Task.sleep(nanoseconds: 100_000_000) }
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            matches = content.windows.filter { window in
                if let id = UInt32(args[1]) { return window.windowID == id }
                return window.title == args[1]
            }
            if !matches.isEmpty { break }
        }
        guard matches.count == 1, let window = matches.first else {
            print("Expected one visible window, found", matches.count)
            exit(1)
        }
        let config = SCStreamConfiguration()
        config.width = Int(window.frame.width) / 2 * 2
        config.height = Int(window.frame.height) / 2 * 2
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        config.capturesAudio = false
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let stream = SCStream(filter: filter, configuration: config, delegate: nil)
        let monitor = Monitor()
        let recording = SCRecordingOutputConfiguration()
        recording.outputURL = URL(fileURLWithPath: args[2])
        recording.outputFileType = .mp4
        let output = SCRecordingOutput(configuration: recording, delegate: monitor)
        try stream.addRecordingOutput(output)
        try await stream.startCapture()
        try await Task.sleep(nanoseconds: UInt64(duration * 1e9))
        try await stream.stopCapture()
        try await monitor.waitForFinish()
        print("Window", window.windowID, config.width, config.height)
    }
}
