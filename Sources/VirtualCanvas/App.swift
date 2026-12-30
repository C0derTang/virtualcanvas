import SwiftUI

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let session = Session()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        if let index = args.firstIndex(of: "--open-png"), index + 1 < args.count {
            do { try session.paper.openPNG(URL(fileURLWithPath: args[index + 1])) }
            catch { NSAlert(error: error).runModal() }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let recorder = session.recording
        if recorder.state == .permission { session.stop() }
        guard recorder.busy else { return .terminateNow }
        recorder.onFinish = { sender.reply(toApplicationShouldTerminate: true) }
        session.stop()
        return .terminateLater
    }
}

@main
struct VirtualCanvasApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    @State private var recorder = CommandLine.arguments.contains("--recorder")

    var body: some Scene {
        Window("VirtualCanvas", id: "studio") {
            if !recorder {
                Studio(session: delegate.session) { recorder = true }
            } else {
                ClipRecorder(session: delegate.session, recording: delegate.session.recording) { recorder = false }
            }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1160, height: 760)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Open PNG…") {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.png]
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    do { try delegate.session.paper.openPNG(url) }
                    catch { NSAlert(error: error).runModal() }
                }.keyboardShortcut("o").disabled(recorder)
            }
        }
    }
}
