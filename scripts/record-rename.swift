// Exercise the release controller without posting events to the desktop.
// verify-launch --dialog separately tests Launch Services and the key window.
import AppKit
import LoomGlass
import LoomGlassGallery
@_spi(LoomTools) import LoomCore
@_spi(LoomTools) import LoomUI

struct CheckFailed: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

func wait(_ seconds: Double) {
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
}

func record(to movie: URL) throws {
    guard !FileManager.default.fileExists(atPath: movie.path) else {
        throw CheckFailed("File exists at \(movie.path)")
    }
    _ = NSApplication.shared
    let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical],
        reason: "Check the rename editor in the release build")
    defer { ProcessInfo.processInfo.endActivity(activity) }
    let host = try LiquidGlassRuntimeController(initialSlug: "dialog", attachOffscreenWindow: true)
    let view = host.view
    guard let window = view.window, let trigger = view.element(id: "stage-dialog-trigger") else {
        throw CheckFailed("Missing rename trigger")
    }
    window.setFrameOrigin(.zero)
    window.orderFrontRegardless()
    host.scrollMain(toOffset: max(0, view.rect(of: trigger).midY - 460))
    wait(0.6)
    let recorder = Process(), pipe = Pipe()
    recorder.executableURL = URL(fileURLWithPath: ".build/record-window").standardizedFileURL
    recorder.arguments = [String(window.windowNumber), movie.path, "16.5"]
    recorder.standardOutput = pipe
    try recorder.run()
    defer { if recorder.isRunning { recorder.terminate() } }
    guard String(decoding: pipe.fileHandleForReading.availableData, as: UTF8.self).hasPrefix("READY") else {
        throw CheckFailed("Recorder could not start")
    }
    var saved = "Spring launch"
    for dark in [false, true] {
        if dark {
            view.handle("toggleTheme", [])
            wait(2.3)
        }
        guard view.runtime.value(of: "isDarkTheme")?.isTruthy == dark else {
            throw CheckFailed("Appearance did not change")
        }
        wait(0.45)
        for (text, code, key) in [(dark ? "发布计划 🌊" : "Summer launch", 36, "\r"), ("Draft", 53, "\u{1b}")] {
            guard let button = view.element(id: "stage-dialog-trigger"), view.automationTap(button) else {
                throw CheckFailed("The board could not be opened")
            }
            wait(0.92)
            guard let editor = window.firstResponder as? NSTextView, editor.string == saved,
                  editor.selectedRange() == NSRange(location: 0, length: saved.utf16.count) else {
                throw CheckFailed("The editor did not select the saved board name")
            }
            let appearance = editor.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
            guard appearance == (dark ? .darkAqua : .aqua) else {
                throw CheckFailed("The selection appearance does not match the current theme")
            }
            for character in text {
                editor.insertText(String(character), replacementRange: editor.selectedRange())
                wait(0.068)
            }
            wait(0.48)
            guard editor.string == text,
                  let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                      context: nil, characters: key, charactersIgnoringModifiers: key,
                      isARepeat: false, keyCode: UInt16(code)) else {
                throw CheckFailed("Could not replace the selection")
            }
            window.sendEvent(event)
            if code == 36 { saved = text }
            wait(0.9)
            guard view.runtime.value(of: "dialogBoardName")?.text == saved,
                  view.element(id: "stage-dialog-name") == nil,
                  view.focused?.style.id == "stage-dialog-trigger", recorder.isRunning else {
                throw CheckFailed("Incorrect value, focus, or dismissal for key \(code)")
            }
            print(dark ? "Dark" : "Light", code == 36 ? "Return" : "Escape", saved)
        }
    }
    while recorder.isRunning { wait(0.03) }
    guard recorder.terminationStatus == 0 else { throw CheckFailed("Recording did not finish") }
}

guard CommandLine.arguments.count == 2 else {
    print("Usage: record-rename <new.mp4>")
    exit(2)
}
do {
    try record(to: URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL)
} catch {
    print("Rename check failed", error)
    exit(1)
}
